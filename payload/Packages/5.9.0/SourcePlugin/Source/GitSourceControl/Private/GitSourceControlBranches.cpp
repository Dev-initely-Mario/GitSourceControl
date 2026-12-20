#include "GitSourceControlBranches.h"
#include "GitSourceControlUtils.h"
#include "HAL/PlatformMisc.h"
#include "Misc/Paths.h"

namespace
{
	bool Run(const FString& Git, const FString& Repo, const FString& Command,
		const TArray<FString>& Args, TArray<FString>& Out, TArray<FString>& Errors)
	{
		return GitSourceControlUtils::RunCommand(Command, Git, Repo, Args,
			TArray<FString>(), Out, Errors);
	}

	bool IsSafeArgument(const FString& Value)
	{
		return !Value.IsEmpty() && !Value.Contains(TEXT("\""))
			&& !Value.Contains(TEXT("\r")) && !Value.Contains(TEXT("\n"));
	}

	FString Quote(const FString& Value)
	{
		FString Normalized = Value;
		// All filesystem paths are already normalized with forward slashes.
		return FString::Printf(TEXT("\"%s\""), *Normalized);
	}
}

bool GitSourceControlBranches::Read(const FString& Git, const FString& Repository, FGitBranchList& OutBranches)
{
	OutBranches = FGitBranchList();
	TArray<FString> Results, Errors;
	if (!Run(Git, Repository, TEXT("for-each-ref"),
		{TEXT("--format=%(HEAD)%09%(refname)%09%(symref)%09END"), TEXT("refs/heads"), TEXT("refs/remotes/origin")},
		Results, Errors))
	{
		return false;
	}
	for (FString Line : Results)
	{
		Line.RemoveFromEnd(TEXT("\r"));
		TArray<FString> Fields;
		Line.ParseIntoArray(Fields, TEXT("\t"), false);
		if (Fields.Num() != 4 || Fields[3] != TEXT("END") || !Fields[2].IsEmpty())
		{
			continue; // Skip symbolic refs such as origin/HEAD.
		}
		const FString& Ref = Fields[1];
		if (Ref.StartsWith(TEXT("refs/heads/")))
		{
			const FString Name = Ref.Mid(11);
			OutBranches.Local.Add(Name);
			if (Fields[0] == TEXT("*"))
			{
				OutBranches.Current = Name;
			}
		}
		else if (Ref.StartsWith(TEXT("refs/remotes/origin/")))
		{
			OutBranches.Remote.Add(Ref.Mid(20));
		}
	}

	if (OutBranches.Current.IsEmpty())
	{
		Results.Reset();
		Errors.Reset();
		// This succeeds for an unborn branch and fails for detached HEAD.
		if (Run(Git, Repository, TEXT("symbolic-ref"), {TEXT("--quiet"), TEXT("--short"), TEXT("HEAD")}, Results, Errors)
			&& Results.Num() > 0)
		{
			OutBranches.Current = Results[0].TrimStartAndEnd();
		}
		else
		{
			OutBranches.Current = TEXT("Detached HEAD");
		}
	}
	OutBranches.Local.Sort();
	OutBranches.Remote.Sort();
	return true;
}

bool GitSourceControlBranches::IsClean(const FString& Git, const FString& Repository, FString& OutReason)
{
	TArray<FString> Changes, Errors;
	// Always check every tracked file, including the plugin if someone tracked it.
	if (!Run(Git, Repository, TEXT("status"), {TEXT("--porcelain=v1"), TEXT("--untracked-files=no")}, Changes, Errors))
	{
		OutReason = TEXT("Could not check the repository status.");
		return false;
	}
	if (Changes.Num() > 0)
	{
		OutReason = TEXT("Commit or revert your tracked changes before switching branches.");
		return false;
	}

	FString PluginPath = FPaths::ConvertRelativePathToFull(FPaths::ProjectPluginsDir() / TEXT("GitSourceControl"));
	FString RepoDirectory = FPaths::ConvertRelativePathToFull(Repository);
	FPaths::NormalizeDirectoryName(RepoDirectory);
	RepoDirectory += TEXT("/");
	FPaths::NormalizeDirectoryName(PluginPath);
	if (!PluginPath.StartsWith(RepoDirectory, ESearchCase::IgnoreCase))
	{
		OutReason = TEXT("The project-local Git plugin is outside the Git repository.");
		return false;
	}
	PluginPath = PluginPath.Mid(RepoDirectory.Len());

	Changes.Reset();
	Errors.Reset();
	const FString Exclude = FString::Printf(TEXT("\":(exclude,top,literal)%s\""), *PluginPath);
	if (!Run(Git, Repository, TEXT("status"),
		{TEXT("--porcelain=v1"), TEXT("--untracked-files=all"), TEXT("--"), TEXT("."), Exclude},
		Changes, Errors))
	{
		OutReason = TEXT("Could not check untracked files.");
		return false;
	}
	if (Changes.Num() > 0)
	{
		OutReason = TEXT("Commit or remove untracked project files before switching branches.");
		return false;
	}
	return true;
}

bool GitSourceControlBranches::LaunchSwitch(const FString& Git, const FString& Repository,
	const FString& TargetRef, FProcHandle& OutProcess, FString& OutReason)
{
#if PLATFORM_WINDOWS
	const FString Script = FPaths::ConvertRelativePathToFull(FPaths::ProjectPluginsDir() / TEXT("GitSourceControl/Resources/SwitchBranch.ps1"));
	FString Project = FPaths::ConvertRelativePathToFull(FPaths::GetProjectFilePath());
	FString Editor = FPlatformProcess::ExecutablePath();
	FString Repo = FPaths::ConvertRelativePathToFull(Repository);
	FString GitPath = Git;
	FPaths::NormalizeFilename(Project);
	FPaths::NormalizeFilename(Editor);
	FPaths::NormalizeFilename(GitPath);
	FPaths::NormalizeDirectoryName(Repo);

	if (!IsSafeArgument(GitPath) || !IsSafeArgument(Repo) || !IsSafeArgument(Project)
		|| !IsSafeArgument(Editor) || !IsSafeArgument(TargetRef) || !IsSafeArgument(Script)
		|| !(TargetRef.StartsWith(TEXT("refs/heads/")) || TargetRef.StartsWith(TEXT("refs/remotes/origin/"))))
	{
		OutReason = TEXT("The branch or an executable path is not supported.");
		return false;
	}
	const FString PowerShell = FPlatformMisc::GetEnvironmentVariable(TEXT("SystemRoot"))
		/ TEXT("System32/WindowsPowerShell/v1.0/powershell.exe");
	if (!FPaths::FileExists(Script) || !FPaths::FileExists(PowerShell) || !FPaths::FileExists(Project))
	{
		OutReason = TEXT("The branch-switch helper, PowerShell, or project file is missing.");
		return false;
	}

	const FString Args = FString::Printf(
		TEXT("-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File %s -EditorPid %u -Git %s -Repository %s -Project %s -Editor %s -TargetRef %s"),
		*Quote(Script), FPlatformProcess::GetCurrentProcessId(), *Quote(GitPath), *Quote(Repo),
		*Quote(Project), *Quote(Editor), *Quote(TargetRef));
	OutProcess = FPlatformProcess::CreateProc(*PowerShell, *Args, true, true, true, nullptr, 0,
		nullptr, nullptr);
	if (!OutProcess.IsValid())
	{
		OutReason = TEXT("Could not start the branch-switch helper. The branch has not changed.");
		return false;
	}
	return true;
#else
	OutReason = TEXT("Safe branch switching is currently implemented for Windows only.");
	return false;
#endif
}
