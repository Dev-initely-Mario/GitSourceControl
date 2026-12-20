#include "GitSourceControlPush.h"
#include "GitSourceControlCommand.h"
#include "GitSourceControlUtils.h"
#include "HAL/PlatformProcess.h"
#include "Misc/ScopeLock.h"

#define LOCTEXT_NAMESPACE "GitSourceControlPush"

void FGitNetworkOperation::SetProgress(const FString& InProgress)
{
	FScopeLock Lock(&ProgressLock);
	Progress = InProgress;
}

FString FGitNetworkOperation::GetProgress() const
{
	FScopeLock Lock(&ProgressLock);
	return Progress;
}

namespace
{
	struct FGitPipe
	{
		void* Read = nullptr;
		void* Write = nullptr;
		~FGitPipe() { FPlatformProcess::ClosePipe(Read, Write); }
		bool Open() { return FPlatformProcess::CreatePipe(Read, Write); }
	};

	// Git and Git LFS send progress on different streams, using CR for updates.
	// Keep progress separate from final diagnostics, and never invent a percentage.
	bool IsProgressLine(const FString& Line)
	{
		return Line.StartsWith(TEXT("Uploading LFS objects:"))
			|| Line.StartsWith(TEXT("Downloading LFS objects:"))
			|| Line.StartsWith(TEXT("Enumerating objects:"))
			|| Line.StartsWith(TEXT("Counting objects:"))
			|| Line.StartsWith(TEXT("Compressing objects:"))
			|| Line.StartsWith(TEXT("Writing objects:"))
			|| Line.StartsWith(TEXT("Receiving objects:"))
			|| Line.StartsWith(TEXT("Resolving deltas:"))
			|| Line.StartsWith(TEXT("remote: Resolving deltas:"))
			|| Line.StartsWith(TEXT("remote: Counting objects:"))
			|| Line.StartsWith(TEXT("remote: Compressing objects:"));
	}

	void ConsumeLine(FString Line, FGitNetworkOperation& Operation, TArray<FString>& Messages)
	{
		Line.TrimStartAndEndInline();
		if (Line.IsEmpty())
		{
			return;
		}
		if (IsProgressLine(Line))
		{
			Operation.SetProgress(Line);
			return;
		}
		// Cap the retained diagnostics rather than filling the log with repeated output.
		if (Messages.Num() >= 200)
		{
			Messages.RemoveAt(0);
		}
		Messages.Add(Line.Left(4096));
	}

	void ConsumePipe(void* Pipe, FString& Pending, FGitNetworkOperation& Operation,
		TArray<FString>& Messages, bool bFlush = false)
	{
		Pending += FPlatformProcess::ReadPipe(Pipe);
		int32 Start = 0;
		for (int32 Index = 0; Index < Pending.Len(); ++Index)
		{
			if (Pending[Index] == TEXT('\r') || Pending[Index] == TEXT('\n'))
			{
				ConsumeLine(Pending.Mid(Start, Index - Start), Operation, Messages);
				Start = Index + 1;
			}
		}
		if (Start > 0)
		{
			Pending.RightChopInline(Start);
		}
		if (bFlush || Pending.Len() > 16384)
		{
			ConsumeLine(Pending, Operation, Messages);
			Pending.Reset();
		}
	}

	bool RunGitStreaming(FGitSourceControlCommand& Command, const TArray<FString>& Arguments)
	{
		FGitNetworkOperation& Operation = *StaticCastSharedRef<FGitNetworkOperation>(Command.Operation);
		const FString Params = FString::Join(Arguments, TEXT(" "));
		FGitPipe StdOut, StdErr;
		if (!StdOut.Open() || !StdErr.Open())
		{
			Command.ErrorMessages.Add(TEXT("Could not open Git output pipes."));
			return false;
		}

		// Pass the working directory separately and invoke git.exe directly, not a shell.
		FProcHandle Process = FPlatformProcess::CreateProc(*Command.PathToGitBinary, *Params,
			false, true, true, nullptr, 0, *Command.PathToRepositoryRoot,
			StdOut.Write, nullptr, StdErr.Write);
		if (!Process.IsValid())
		{
			Command.ErrorMessages.Add(TEXT("Could not start Git."));
			return false;
		}

		FString OutPending, ErrPending;
		TArray<FString> OutMessages, ErrMessages;
		while (FPlatformProcess::IsProcRunning(Process))
		{
			ConsumePipe(StdOut.Read, OutPending, Operation, OutMessages);
			ConsumePipe(StdErr.Read, ErrPending, Operation, ErrMessages);
			FPlatformProcess::Sleep(0.05f);
		}
		ConsumePipe(StdOut.Read, OutPending, Operation, OutMessages, true);
		ConsumePipe(StdErr.Read, ErrPending, Operation, ErrMessages, true);

		int32 ReturnCode = -1;
		const bool bSucceeded = FPlatformProcess::GetProcReturnCode(Process, &ReturnCode) && ReturnCode == 0;
		FPlatformProcess::CloseProc(Process);

		Command.InfoMessages.Append(OutMessages);
		if (bSucceeded)
		{
			// Git's normal progress and informational messages may be written to stderr.
			Command.InfoMessages.Append(ErrMessages);
		}
		else
		{
			Command.ErrorMessages.Append(ErrMessages);
			Command.ErrorMessages.Add(FString::Printf(TEXT("Git exited with code %d."), ReturnCode));
		}
		return bSucceeded;
	}
}


FText FGitPush::GetInProgressString() const
{
	return LOCTEXT("PushInProgress", "Pushing Git commits...");
}

bool FGitPushWorker::Execute(FGitSourceControlCommand& InCommand)
{
	check(InCommand.Operation->GetName() == GetName());

	if (InCommand.PathToGitBinary.IsEmpty() || InCommand.PathToRepositoryRoot.IsEmpty())
	{
		InCommand.ErrorMessages.Add(TEXT("Git executable or repository path is missing."));
		return false;
	}

	// Query tracking configuration, not just the existence of the remote-tracking ref.
	// This also works when a previously configured remote-tracking ref is missing.
	TArray<FString> Branches;
	const TArray<FString> Query = {
		TEXT("--format=%(HEAD)%09%(upstream:remotename)%09%(upstream:remoteref)%09END"),
		TEXT("refs/heads")
	};
	if (!GitSourceControlUtils::RunCommand(TEXT("for-each-ref"),
		InCommand.PathToGitBinary, InCommand.PathToRepositoryRoot,
		Query, TArray<FString>(), Branches, InCommand.ErrorMessages))
	{
		InCommand.ErrorMessages.Add(TEXT("Failed to determine the current Git branch."));
		return false;
	}

	TArray<FString> Fields;
	for (FString Line : Branches)
	{
		// Remove CR from Windows output, without removing the tab delimiters.
		Line.RemoveFromEnd(TEXT("\r"));
		if (Line.StartsWith(TEXT("*\t")))
		{
			Line.ParseIntoArray(Fields, TEXT("\t"), false);
			break;
		}
	}

	if (Fields.Num() != 4 || Fields[3] != TEXT("END"))
	{
		InCommand.ErrorMessages.Add(TEXT("Push requires a checked-out branch with at least one commit. Detached HEAD is not supported."));
		return false;
	}

	const FString& Remote = Fields[1];
	const FString& RemoteRef = Fields[2];

	TArray<FString> Parameters = {
		TEXT("-c"), TEXT("lfs.forceprogress=true"), TEXT("push"),
		TEXT("--progress"), TEXT("--porcelain"), TEXT("--no-force"), TEXT("--no-follow-tags")
	};

	if (Remote.IsEmpty() && RemoteRef.IsEmpty())
	{
		// Use the original provider's default remote and create the upstream.
		Parameters.Add(TEXT("--set-upstream"));
		Parameters.Add(TEXT("--"));
		Parameters.Add(TEXT("origin"));
		Parameters.Add(TEXT("HEAD"));
	}
	else
	{
		// Explicit refspec prevents remote.push configuration from pushing other branches.
		// Quotes/backslashes are rejected because the native helper expects raw command-line arguments.
		if (Remote.IsEmpty() || Remote == TEXT(".") || !RemoteRef.StartsWith(TEXT("refs/heads/"))
			|| Remote.Contains(TEXT("\"")) || Remote.Contains(TEXT("\\"))
			|| RemoteRef.Contains(TEXT("\"")) || RemoteRef.Contains(TEXT("\\")))
		{
			InCommand.ErrorMessages.Add(TEXT("The current branch does not have a supported remote branch configured."));
			return false;
		}
		Parameters.Add(TEXT("--"));
		Parameters.Add(FString::Printf(TEXT("\"%s\""), *Remote));
		Parameters.Add(FString::Printf(TEXT("\"HEAD:%s\""), *RemoteRef));
	}

	// Force actual LFS progress even when stdout is a pipe; this does not change Git config.
	const bool bSucceeded = RunGitStreaming(InCommand, Parameters);
	if (!bSucceeded)
	{
		InCommand.ErrorMessages.Add(TEXT("Git push failed. Check the remote, authentication, and whether the remote branch has received new commits."));
	}
	return bSucceeded;
}

FText FGitFetchBranches::GetInProgressString() const
{
	return LOCTEXT("FetchInProgress", "Fetching remote branches...");
}

bool FGitFetchBranchesWorker::Execute(FGitSourceControlCommand& InCommand)
{
	if (InCommand.PathToGitBinary.IsEmpty() || InCommand.PathToRepositoryRoot.IsEmpty())
	{
		InCommand.ErrorMessages.Add(TEXT("Git executable or repository path is missing."));
		return false;
	}
	// Explicitly update origin's remote-tracking refs only. No local branch or asset is changed.
	const TArray<FString> Parameters = {
		TEXT("fetch"), TEXT("--progress"), TEXT("--prune"), TEXT("--no-tags"), TEXT("--no-recurse-submodules"),
		TEXT("origin"), TEXT("+refs/heads/*:refs/remotes/origin/*")
	};
	return RunGitStreaming(InCommand, Parameters);
}

#undef LOCTEXT_NAMESPACE
