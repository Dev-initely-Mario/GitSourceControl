#pragma once

#include "CoreMinimal.h"
#include "SourceControlOperationBase.h"
#include "IGitSourceControlWorker.h"
#include "HAL/CriticalSection.h"

/** Progress is written by the Git worker and read from the editor thread. */
class FGitNetworkOperation : public FSourceControlOperationBase
{
public:
	void SetProgress(const FString& InProgress);
	FString GetProgress() const;

private:
	mutable FCriticalSection ProgressLock;
	FString Progress;
};

/** A repository-level operation. No files are staged or committed by Push. */
class FGitPush final : public FGitNetworkOperation
{
public:
	virtual FName GetName() const override { return TEXT("Push"); }
	virtual FText GetInProgressString() const override;
};

class FGitPushWorker final : public IGitSourceControlWorker
{
public:
	virtual FName GetName() const override { return TEXT("Push"); }
	virtual bool Execute(FGitSourceControlCommand& InCommand) override;
	virtual bool UpdateStates() const override { return false; }
};

/** Update origin's remote-tracking branches without changing the working tree. */
class FGitFetchBranches final : public FGitNetworkOperation
{
public:
	virtual FName GetName() const override { return TEXT("FetchBranches"); }
	virtual FText GetInProgressString() const override;
};

class FGitFetchBranchesWorker final : public IGitSourceControlWorker
{
public:
	virtual FName GetName() const override { return TEXT("FetchBranches"); }
	virtual bool Execute(FGitSourceControlCommand& InCommand) override;
	virtual bool UpdateStates() const override { return false; }
};
