// Copyright Epic Games, Inc. All Rights Reserved.

#include "GitSourceControlModule.h"
#include "Misc/App.h"
#include "HAL/PlatformProcess.h"
#include "Modules/ModuleManager.h"
#include "GitSourceControlOperations.h"
#include "Features/IModularFeatures.h"
#include "GitSourceControlPush.h"
#include "GitSourceControlBranches.h"
#include "Containers/Ticker.h"
#include "HAL/PlatformTime.h"
#include "Misc/MessageDialog.h"
#include "Editor.h"
#include "Engine/Engine.h"
#include "FileHelpers.h"
#include "ISourceControlModule.h"
#include "ToolMenus.h"
#include "Framework/Commands/UIAction.h"
#include "Framework/Notifications/NotificationManager.h"
#include "Widgets/Notifications/SNotificationList.h"

#define LOCTEXT_NAMESPACE "GitSourceControl"

template<typename Type>
static TSharedRef<IGitSourceControlWorker, ESPMode::ThreadSafe> CreateWorker()
{
	return MakeShareable( new Type() );
}

void FGitSourceControlModule::StartupModule()
{
	// Register our operations
	GitSourceControlProvider.RegisterWorker( "Connect", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitConnectWorker> ) );
	// Note: this provider does not uses the "CheckOut" command, which is a Perforce "lock", as Git has no lock command (all tracked files in the working copy are always already checked-out).
	GitSourceControlProvider.RegisterWorker( "UpdateStatus", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitUpdateStatusWorker> ) );
	GitSourceControlProvider.RegisterWorker( "MarkForAdd", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitMarkForAddWorker> ) );
	GitSourceControlProvider.RegisterWorker( "Delete", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitDeleteWorker> ) );
	GitSourceControlProvider.RegisterWorker( "Revert", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitRevertWorker> ) );
	GitSourceControlProvider.RegisterWorker( "Sync", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitSyncWorker> ) );
	GitSourceControlProvider.RegisterWorker( "CheckIn", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitCheckInWorker> ) );
	GitSourceControlProvider.RegisterWorker( "Copy", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitCopyWorker> ) );
	GitSourceControlProvider.RegisterWorker( "Resolve", FGetGitSourceControlWorker::CreateStatic( &CreateWorker<FGitResolveWorker> ) );

	GitSourceControlProvider.RegisterWorker("Push", FGetGitSourceControlWorker::CreateStatic(&CreateWorker<FGitPushWorker>));
	GitSourceControlProvider.RegisterWorker("FetchBranches", FGetGitSourceControlWorker::CreateStatic(&CreateWorker<FGitFetchBranchesWorker>));

	// load our settings
	GitSourceControlSettings.LoadSettings();

	// Bind our source control provider to the editor
	IModularFeatures::Get().RegisterModularFeature( "SourceControl", &GitSourceControlProvider );

	// Extend the existing Revision Control dropdown once Slate is ready.
	PushMenuStartupHandle = UToolMenus::RegisterStartupCallback(
		FSimpleMulticastDelegate::FDelegate::CreateRaw(this, &FGitSourceControlModule::RegisterPushMenu));
}

void FGitSourceControlModule::ShutdownModule()
{
	if (UIRefreshTicker.IsValid())
	{
		FTSTicker::GetCoreTicker().RemoveTicker(UIRefreshTicker);
	}
	if (BranchSwitchProcess.IsValid())
	{
		// The detached helper must survive the editor exit.
		FPlatformProcess::CloseProc(BranchSwitchProcess);
	}
	UToolMenus::UnRegisterStartupCallback(PushMenuStartupHandle);
	if (UToolMenus* Menus = UToolMenus::TryGet())
	{
		Menus->UnregisterOwnerByName("NativeGitPush");
	}

	// Do not unload this module while its push worker is still running.
	PushNotification.Reset();
	while (bPushInProgress)
	{
		GitSourceControlProvider.Tick();
		if (bPushInProgress)
		{
			FPlatformProcess::Sleep(0.01f);
		}
	}

	// shut down the provider, as this module is going away
	GitSourceControlProvider.Close();

	// unbind provider from editor
	IModularFeatures::Get().UnregisterModularFeature("SourceControl", &GitSourceControlProvider);
}

void FGitSourceControlModule::RegisterPushMenu()
{
	const FToolMenuOwnerScoped Owner("NativeGitPush");
	UToolMenu* Menu = UToolMenus::Get()->ExtendMenu("StatusBar.ToolBar.SourceControl");
	FToolMenuSection& Section = Menu->AddSection("NativeGitPushActions", LOCTEXT("GitActions", "Git"), FToolMenuInsert(NAME_None, EToolMenuInsertType::First));

	Section.AddDynamicEntry("NativeGitPushDynamic", FNewToolMenuSectionDelegate::CreateLambda(
		[this](FToolMenuSection& InSection)
		{
			if (IsGitProviderActive())
			{
				AddBranchMenu(InSection);
				if (BranchSwitchProcess.IsValid())
				{
					InSection.AddMenuEntry("NativeGitCancelSwitch",
						LOCTEXT("CancelSwitch", "Cancel pending branch switch"),
						LOCTEXT("CancelSwitchTooltip", "Cancel the waiting helper while the editor is still open."),
						FSlateIcon(), FUIAction(FExecuteAction::CreateRaw(this, &FGitSourceControlModule::CancelBranchSwitch)));
				}
				InSection.AddMenuEntry(
					"NativeGitPush",
					LOCTEXT("PushLabel", "Push"),
					LOCTEXT("PushTooltip", "Push committed changes on the current Git branch to its remote. Set up origin on the first push."),
					FSlateIcon(),
					FUIAction(
						FExecuteAction::CreateRaw(this, &FGitSourceControlModule::Push),
						FCanExecuteAction::CreateRaw(this, &FGitSourceControlModule::CanPush)));
				InSection.AddMenuEntry(
					"NativeGitFetchBranches",
					LOCTEXT("FetchBranchesLabel", "Fetch Branches"),
					LOCTEXT("FetchBranchesTooltip", "Refresh origin's remote-tracking branches without changing local files."),
					FSlateIcon(),
					FUIAction(
						FExecuteAction::CreateRaw(this, &FGitSourceControlModule::FetchBranches),
						FCanExecuteAction::CreateRaw(this, &FGitSourceControlModule::CanPush)));
			}
		}));
	UIRefreshTicker = FTSTicker::GetCoreTicker().AddTicker(
		FTickerDelegate::CreateRaw(this, &FGitSourceControlModule::TickUI), 0.2f);
}

bool FGitSourceControlModule::IsGitProviderActive() const
{
	ISourceControlModule& SourceControl = ISourceControlModule::Get();
	return SourceControl.IsEnabled() && &SourceControl.GetProvider() == &GitSourceControlProvider;
}

bool FGitSourceControlModule::CanPush() const
{
	return IsGitProviderActive() && GitSourceControlProvider.IsAvailable()
		&& !bPushInProgress && !BranchSwitchProcess.IsValid() && !GitSourceControlProvider.HasPendingCommands();
}

void FGitSourceControlModule::Push()
{
	if (CanPush())
	{
		StartNetworkOperation(ISourceControlOperation::Create<FGitPush>());
	}
}

void FGitSourceControlModule::FetchBranches()
{
	if (CanPush())
	{
		StartNetworkOperation(ISourceControlOperation::Create<FGitFetchBranches>());
	}
}

void FGitSourceControlModule::StartNetworkOperation(
	const TSharedRef<FGitNetworkOperation, ESPMode::ThreadSafe>& Operation)
{
	bPushInProgress = true;
	ActiveNetworkOperation = Operation;
	NetworkStartTime = FPlatformTime::Seconds();

	FNotificationInfo Info(Operation->GetInProgressString());
	Info.bFireAndForget = false;
	Info.bUseSuccessFailIcons = true;
	Info.bUseThrobber = true;
	Info.ExpireDuration = 5.0f;

	if (TSharedPtr<SNotificationItem> Item = FSlateNotificationManager::Get().AddNotification(Info))
	{
		Item->SetCompletionState(SNotificationItem::CS_Pending);
		PushNotification = Item;
	}

	GitSourceControlProvider.Execute(
		Operation, TArray<FString>(), EConcurrency::Asynchronous,
		FSourceControlOperationComplete::CreateRaw(this, &FGitSourceControlModule::OnPushComplete));
}

bool FGitSourceControlModule::TickUI(float DeltaTime)
{
	if (BranchSwitchProcess.IsValid() && !FPlatformProcess::IsProcRunning(BranchSwitchProcess))
	{
		FPlatformProcess::CloseProc(BranchSwitchProcess);
		BranchSwitchProcess = FProcHandle();
	}
	if (ActiveNetworkOperation.IsValid())
	{
		if (TSharedPtr<SNotificationItem> Item = PushNotification.Pin())
		{
			const int32 ElapsedSeconds = static_cast<int32>(FPlatformTime::Seconds() - NetworkStartTime);
			const FString Detail = ActiveNetworkOperation->GetProgress();
			const FString Header = ActiveNetworkOperation->GetInProgressString().ToString();
			const FString Activity = Detail.IsEmpty()
				? (ElapsedSeconds >= 15 ? TEXT("Waiting for Git output (check authentication if needed)...") : TEXT("Waiting for Git output..."))
				: Detail;
			Item->SetText(FText::FromString(FString::Printf(
				TEXT("%s (%ds)\n%s"), *Header, ElapsedSeconds, *Activity)));
		}
	}
	return true;
}

void FGitSourceControlModule::OnPushComplete(const FSourceControlOperationRef& InOperation, ECommandResult::Type InResult)
{
	bPushInProgress = false;
	ActiveNetworkOperation.Reset();
	const bool bSucceeded = InResult == ECommandResult::Succeeded;
	const bool bFetch = InOperation->GetName() == TEXT("FetchBranches");
	const FText Result = bSucceeded
		? (bFetch ? LOCTEXT("FetchSucceeded", "Remote branches refreshed.") : LOCTEXT("PushSucceeded", "Git push completed successfully."))
		: (bFetch ? LOCTEXT("FetchFailed", "Fetching branches failed. See Message Log > Source Control.")
			: LOCTEXT("PushFailed", "Git push failed. See Message Log > Source Control for details."));

	if (TSharedPtr<SNotificationItem> Item = PushNotification.Pin())
	{
		Item->SetText(Result);
		Item->SetCompletionState(bSucceeded ? SNotificationItem::CS_Success : SNotificationItem::CS_Fail);
		Item->ExpireAndFadeout();
	}
	PushNotification.Reset();
}

void FGitSourceControlModule::AddBranchMenu(FToolMenuSection& Section)
{
	FGitBranchList Branches;
	FString Current = GitSourceControlProvider.GetBranchName();
	if (CanPush() && GitSourceControlBranches::Read(GitSourceControlSettings.GetBinaryPath(),
		GitSourceControlProvider.GetPathToRepositoryRoot(), Branches))
	{
		Current = Branches.Current;
	}
	if (Current.IsEmpty())
	{
		Current = TEXT("Unknown");
	}
	Section.AddSubMenu(
		"NativeGitBranch",
		FText::Format(LOCTEXT("CurrentBranch", "Branch: {0}"), FText::FromString(Current)),
		LOCTEXT("SwitchBranchTooltip", "Switch branches. The editor will reopen after the switch."),
		FNewToolMenuDelegate::CreateRaw(this, &FGitSourceControlModule::PopulateBranchMenu),
		false, FSlateIcon(), true);
}

void FGitSourceControlModule::PopulateBranchMenu(UToolMenu* Menu)
{
	FToolMenuSection& Local = Menu->FindOrAddSection("NativeGitLocalBranches");
	if (!CanSwitchBranch())
	{
		Local.AddMenuEntry("NativeGitBranchBusy", LOCTEXT("BranchBusy", "Finish the current operation or stop Play In Editor"),
			FText::GetEmpty(), FSlateIcon(), FUIAction(FExecuteAction(), FCanExecuteAction::CreateLambda([] { return false; })));
		return;
	}

	FGitBranchList Branches;
	if (!GitSourceControlBranches::Read(GitSourceControlSettings.GetBinaryPath(),
		GitSourceControlProvider.GetPathToRepositoryRoot(), Branches))
	{
		Local.AddMenuEntry("NativeGitBranchReadFailed", LOCTEXT("BranchReadFailed", "Could not read branches"),
			FText::GetEmpty(), FSlateIcon(), FUIAction(FExecuteAction(), FCanExecuteAction::CreateLambda([] { return false; })));
		return;
	}
	int32 Index = 0;
	for (const FString& Name : Branches.Local)
	{
		const bool bCurrent = Name == Branches.Current;
		const FString Label = bCurrent ? Name + TEXT(" (current)") : Name;
		const FString Target = TEXT("refs/heads/") + Name;
		Local.AddMenuEntry(FName(*FString::Printf(TEXT("LocalBranch_%d"), Index++)),
			FText::FromString(Label), LOCTEXT("LocalBranchTooltip", "Switch to this local branch and reopen the editor."),
			FSlateIcon(), FUIAction(
				FExecuteAction::CreateRaw(this, &FGitSourceControlModule::SwitchBranch, Target),
				FCanExecuteAction::CreateLambda([this, bCurrent] { return !bCurrent && CanSwitchBranch(); })));
	}

	FToolMenuSection& Remote = Menu->AddSection("NativeGitRemoteBranches", LOCTEXT("RemoteBranches", "Remote branches (origin)"));
	Index = 0;
	for (const FString& Name : Branches.Remote)
	{
		// A local branch with this name is already selectable above.
		if (Branches.Local.Contains(Name))
		{
			continue;
		}
		const FString Target = TEXT("refs/remotes/origin/") + Name;
		Remote.AddMenuEntry(FName(*FString::Printf(TEXT("RemoteBranch_%d"), Index++)),
			FText::FromString(TEXT("origin/") + Name),
			LOCTEXT("RemoteBranchTooltip", "Create a local tracking branch, switch to it, and reopen the editor."),
			FSlateIcon(), FUIAction(
				FExecuteAction::CreateRaw(this, &FGitSourceControlModule::SwitchBranch, Target),
				FCanExecuteAction::CreateRaw(this, &FGitSourceControlModule::CanSwitchBranch)));
	}
	if (Index == 0)
	{
		Remote.AddMenuEntry("NativeGitNoRemoteBranches",
			LOCTEXT("NoRemoteBranches", "No additional remote branches. Use Fetch Branches to refresh."),
			FText::GetEmpty(), FSlateIcon(), FUIAction(FExecuteAction(), FCanExecuteAction::CreateLambda([] { return false; })));
	}
}

bool FGitSourceControlModule::CanSwitchBranch() const
{
#if PLATFORM_WINDOWS
	return CanPush() && GEditor != nullptr && GEditor->PlayWorld == nullptr;
#else
	return false;
#endif
}

void FGitSourceControlModule::SwitchBranch(FString TargetRef)
{
	if (!CanSwitchBranch())
	{
		return;
	}

	TArray<UPackage*> DirtyPackages;
	UEditorLoadingAndSavingUtils::GetDirtyMapPackages(DirtyPackages);
	UEditorLoadingAndSavingUtils::GetDirtyContentPackages(DirtyPackages);
	if (DirtyPackages.Num() > 0)
	{
		FMessageDialog::Open(EAppMsgType::Ok, LOCTEXT("DirtyPackages", "Save all unsaved assets before switching branches."));
		return;
	}

	FString Reason;
	const FString Git = GitSourceControlSettings.GetBinaryPath();
	const FString Repo = GitSourceControlProvider.GetPathToRepositoryRoot();
	if (!GitSourceControlBranches::IsClean(Git, Repo, Reason))
	{
		FMessageDialog::Open(EAppMsgType::Ok, FText::FromString(Reason));
		return;
	}
	const FText Confirm = FText::Format(
		LOCTEXT("SwitchConfirm", "Switch to {0}? Unreal Editor will close, Git will switch branches, and the project will reopen. No changes will be discarded."),
		FText::FromString(TargetRef));
	if (FMessageDialog::Open(EAppMsgType::YesNo, Confirm) != EAppReturnType::Yes)
	{
		return;
	}
	if (!GitSourceControlBranches::LaunchSwitch(Git, Repo, TargetRef, BranchSwitchProcess, Reason))
	{
		FMessageDialog::Open(EAppMsgType::Ok, FText::FromString(Reason));
		return;
	}
	// The helper waits for complete editor exit before touching the working tree.
	// Use the editor's normal deferred quit path so quit-related save prompts are retained.
	GEngine->HandleDeferCommand(TEXT("QUIT_EDITOR"), *GLog);
}

void FGitSourceControlModule::CancelBranchSwitch()
{
	if (BranchSwitchProcess.IsValid())
	{
		// In this editor process the helper can only be waiting for our exit.
		FPlatformProcess::TerminateProc(BranchSwitchProcess, true);
		FPlatformProcess::CloseProc(BranchSwitchProcess);
		BranchSwitchProcess = FProcHandle();
	}
}

void FGitSourceControlModule::SaveSettings()
{
	if (FApp::IsUnattended() || IsRunningCommandlet())
	{
		return;
	}

	GitSourceControlSettings.SaveSettings();
}

IMPLEMENT_MODULE(FGitSourceControlModule, GitSourceControl);

#undef LOCTEXT_NAMESPACE
