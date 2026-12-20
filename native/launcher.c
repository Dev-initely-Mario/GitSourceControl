/*
 * Minimal standalone Win64 setup launcher.
 * No networking, elevation, registry writes or installation logic in the launcher.
 * It writes the embedded setup script into a new temporary directory,
 * starts Windows PowerShell hidden, waits, and removes its temporary bootstrap.
 */
#include <stdint.h>
#include <stddef.h>

typedef uint16_t WCHAR;
typedef uint16_t WORD;
typedef uint32_t DWORD;
typedef int32_t BOOL;
typedef void *HANDLE;

typedef struct {
    DWORD cb;
    WCHAR *lpReserved, *lpDesktop, *lpTitle;
    DWORD dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars;
    DWORD dwFillAttribute, dwFlags;
    WORD wShowWindow, cbReserved2;
    unsigned char *lpReserved2;
    HANDLE hStdInput, hStdOutput, hStdError;
} STARTUPINFOW;
typedef struct {
    HANDLE hProcess, hThread;
    DWORD dwProcessId, dwThreadId;
} PROCESS_INFORMATION;
_Static_assert(sizeof(STARTUPINFOW)==104, "Win64 STARTUPINFO layout");
_Static_assert(sizeof(PROCESS_INFORMATION)==24, "Win64 PROCESS_INFORMATION layout");

extern DWORD GetTempPathW(DWORD,WCHAR *);
extern unsigned int GetTempFileNameW(const WCHAR *,const WCHAR *,unsigned int,WCHAR *);
extern BOOL DeleteFileW(const WCHAR *);
extern BOOL CreateDirectoryW(const WCHAR *,void *);
extern BOOL RemoveDirectoryW(const WCHAR *);
extern HANDLE CreateFileW(const WCHAR *,DWORD,DWORD,void *,DWORD,DWORD,HANDLE);
extern BOOL WriteFile(HANDLE,const void *,DWORD,DWORD *,void *);
extern BOOL CloseHandle(HANDLE);
extern unsigned int GetSystemDirectoryW(WCHAR *,unsigned int);
extern BOOL CreateProcessW(const WCHAR *,WCHAR *,void *,void *,BOOL,DWORD,void *,const WCHAR *,STARTUPINFOW *,PROCESS_INFORMATION *);
extern DWORD WaitForSingleObject(HANDLE,DWORD);
extern BOOL GetExitCodeProcess(HANDLE,DWORD *);
extern void ExitProcess(DWORD) __attribute__((noreturn));
extern int MessageBoxW(void *,const WCHAR *,const WCHAR *,unsigned int);

#include "bootstrap.h"

static WCHAR temp_path[1024], stage[1024], script_path[1024], ps_path[1024], command[4096];
static STARTUPINFOW si;
static PROCESS_INFORMATION pi;
static int append(WCHAR *dest,size_t cap,const WCHAR *src) {
    size_t i=0,j=0;
    while(i<cap && dest[i]) i++;
    if(i==cap) return 0;
    while(src[j]) {
        if(i+1>=cap) return 0;
        dest[i++]=src[j++];
    }
    dest[i]=0; return 1;
}
static void fail(const WCHAR *message) __attribute__((noreturn));
static void fail(const WCHAR *message) {
    MessageBoxW(0,message,L"Git for Unreal Engine - Setup",0x00050010);
    ExitProcess(1);
}
static void cleanup(void) {
    if(script_path[0]) DeleteFileW(script_path);
    if(stage[0]) RemoveDirectoryW(stage);
}
void mainCRTStartup(void) {
    DWORD n=GetTempPathW(1024,temp_path);
    if(!n || n>=1024) fail(L"Could not locate the Windows temporary directory.");
    if(!GetTempFileNameW(temp_path,L"UGS",0,stage)) fail(L"Could not create a temporary setup location.");
    if(!DeleteFileW(stage) || !CreateDirectoryW(stage,0)) fail(L"Could not create the setup directory.");
    if(!append(script_path,1024,stage) || !append(script_path,1024,L"\\Setup.ps1")) {
        cleanup(); fail(L"The temporary path is too long.");
    }
    HANDLE file=CreateFileW(script_path,0x40000000,0,0,1,0x80,0);
    if(file==(HANDLE)(intptr_t)-1) { cleanup(); fail(L"Could not write the setup program."); }
    size_t total=0;
    const size_t bootstrap_size=(uintptr_t)bootstrap_script_end-(uintptr_t)bootstrap_script;
    while(total<bootstrap_size) {
        DWORD written=0;
        if(!WriteFile(file,bootstrap_script+total,(DWORD)(bootstrap_size-total),&written,0) || !written) {
            CloseHandle(file); cleanup(); fail(L"Could not extract the setup program.");
        }
        total+=written;
    }
    CloseHandle(file);
    n=GetSystemDirectoryW(ps_path,1024);
    if(!n || n>=1024 || !append(ps_path,1024,L"\\WindowsPowerShell\\v1.0\\powershell.exe")) {
        cleanup(); fail(L"Windows PowerShell was not found.");
    }
    if(!append(command,4096,L"\"") || !append(command,4096,ps_path) ||
       !append(command,4096,L"\" -NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy Bypass -File \"") ||
       !append(command,4096,script_path) || !append(command,4096,L"\"")) {
        cleanup(); fail(L"The setup command line was too long.");
    }

    /* No SW_HIDE override: it can hide the first WinForms window.
       CREATE_NO_WINDOW applies only to the PowerShell console. */
    si.cb=sizeof(si); si.dwFlags=0; si.wShowWindow=0;
    /* CREATE_NO_WINDOW, no inherited handles; the GUI itself is WinForms. */
    if(!CreateProcessW(ps_path,command,0,0,0,0x08000000,0,stage,&si,&pi)) {
        cleanup(); fail(L"Could not start the graphical setup. Windows PowerShell is required.");
    }
    CloseHandle(pi.hThread);
    if(WaitForSingleObject(pi.hProcess,0xffffffff)!=0) {
        CloseHandle(pi.hProcess); fail(L"Could not wait for the setup process.");
    }
    DWORD code=1;
    GetExitCodeProcess(pi.hProcess,&code);
    CloseHandle(pi.hProcess);
    cleanup();
    if(code != 0) fail(L"The graphical setup could not start or ended with an error. Check the latest Startup log in %LOCALAPPDATA%\\UnrealGitSetup\\Logs.");
    ExitProcess(code);
}
