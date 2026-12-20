#pragma once

#include "CoreMinimal.h"
#include "HAL/PlatformProcess.h"

class FGitSourceControlProvider;

struct FGitBranchList
{
	FString Current;
	TArray<FString> Local;
	TArray<FString> Remote;
};

namespace GitSourceControlBranches
{
	/** Reads existing local branches and origin's known remote-tracking branches. */
	bool Read(const FString& Git, const FString& Repository, FGitBranchList& OutBranches);

	/** Check on-disk changes without counting our own untracked project-local plugin. */
	bool IsClean(const FString& Git, const FString& Repository, FString& OutReason);

	/** Start the Windows helper, which waits for the editor to close before changing files. */
	bool LaunchSwitch(const FString& Git, const FString& Repository,
		const FString& TargetRef, FProcHandle& OutProcess, FString& OutReason);
}
