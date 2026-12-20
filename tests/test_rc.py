from pathlib import Path
import tempfile, json, subprocess, shutil, sys, os, shlex
payload=Path(__file__).resolve().parents[1]/'payload'
pwsh=sys.argv[1]
def ps(script):
 return subprocess.run([pwsh,'-NoLogo','-NoProfile','-Command',script],capture_output=True,text=True)
def q(p): return "'" + str(p).replace("'","''") + "'"
def run(engine,project,version,receipt,mode='Precompiled'):
 result=project.parent/'WorkerResult.json'
 result.unlink(missing_ok=True)
 args=[pwsh,'-NoLogo','-NoProfile','-File',str(payload/'Install.ps1'),'-ProjectRoot',str(project),'-EngineVersion',version,'-AcceptancePath',str(receipt),'-Mode',mode,'-AcceptUpdate','-ResultPath',str(result)]
 if engine is not None: args+=['-EngineRoot',str(engine)]
 run_result=subprocess.run(args,capture_output=True,text=True)
 assert result.is_file(),(run_result.stdout,run_result.stderr)
 record=json.loads(result.read_text(encoding='utf-8-sig'))
 assert record['schema']==1 and record['engineVersion']==version and record['mode']==mode
 assert record['status']==('success' if run_result.returncode==0 else 'failure'),record
 if record['status']=='success':
  assert Path(record['installedPath'])==project/'Plugins/GitSourceControl'
 else:
  assert record['message']
 return run_result
with tempfile.TemporaryDirectory(prefix='GitSetupTest ') as tmp:
 t=Path(tmp)
 # Use isolated discovery data rather than the machine's actual launcher registry.
 os.environ['ProgramData']=str(t/'ProgramData')
 manifest=t/'ProgramData/Epic/UnrealEngineLauncher/LauncherInstalled.dat'
 manifest.parent.mkdir(parents=True)
 for ver,bid in [('5.8.4','55116800'),('5.9.0','61469031')]:
  engine=t/f'Engine {ver}'; project=t/f'Project {ver}'
  (engine/'Engine/Build').mkdir(parents=True)
  (engine/'Engine/Binaries/Win64').mkdir(parents=True)
  project.mkdir(); (project/'Test.uproject').write_text('{}')
  version=engine/'Engine/Build/Build.version'
  major,minor,patch=map(int,ver.split('.'))
  version.write_text(json.dumps(dict(MajorVersion=major,MinorVersion=minor,PatchVersion=patch)))
  binary=engine/'Engine/Binaries/Win64'; (binary/'UnrealEditor.exe').touch()
  modules=binary/'UnrealEditor.modules'; modules.write_text(json.dumps({'BuildId':bid}))
  actual=payload/'Packages'/ver/'Precompiled'
  receipt=t/f'Acceptance-{ver}.json'
  r=ps(f". {q(payload/'Acceptance.ps1')}; Save-Acceptance {q(payload)} {q(ver)} {q(receipt)}")
  assert r.returncode==0,(r.stdout,r.stderr)
  d=json.loads(receipt.read_text(encoding='utf-8-sig'))
  assert d['licenseAccepted'] and d['betaRiskAccepted'] and d['engineVersion']==ver
  dest=project/'Plugins/GitSourceControl'
  r=run(engine,project,ver,t/'missing.json')
  assert r.returncode!=0 and not dest.exists(),r.stdout
  print(f'PASS {ver}: missing consent blocks install')
  bad=t/f'bad-{ver}.json'; d['betaRiskAccepted']=False; bad.write_text(json.dumps(d))
  r=run(engine,project,ver,bad)
  assert r.returncode!=0 and not dest.exists(),r.stdout
  print(f'PASS {ver}: beta refusal blocks install')
  other='5.9' if ver=='5.8.4' else '5.8'
  (project/'Test.uproject').write_text(json.dumps({'EngineAssociation':other}))
  r=run(engine,project,ver,receipt)
  assert r.returncode!=0 and 'Project is associated' in r.stdout and not dest.exists(),r.stdout
  (project/'Test.uproject').write_text(json.dumps({'EngineAssociation':'.'.join(ver.split('.')[:2])}))
  print(f'PASS {ver}: mismatched project engine rejected')
  r=run(engine,project,ver,receipt)
  assert r.returncode==0,(r.stdout,r.stderr)
  dll='Binaries/Win64/UnrealEditor-GitSourceControl.dll'
  assert (dest/dll).read_bytes()==(actual/dll).read_bytes()
  assert not (dest/'Source').exists() and (dest/'Resources/SwitchBranch.ps1').exists()
  assert (dest/'Licenses/BetaNotice.txt').is_file()
  assert (dest/'Licenses/Epic-EULA.pdf').read_bytes()==(payload/'Licenses'/'UE-5.9.0.pdf').read_bytes()
  assert d['fullOfflinePageCopyIncluded']
  assert not (engine/'Engine/Build/BatchFiles/RunUAT.bat').exists()
  print(f'PASS {ver}: precompiled no-toolchain installation, exact DLL and notices')
  project_only=t/f'Project without engine path {ver}'
  project_only.mkdir()
  (project_only/'Test.uproject').write_text(json.dumps({'EngineAssociation':'.'.join(ver.split('.')[:2])}))
  manifest.write_text(json.dumps({'InstallationList':[]}))
  r=run(None,project_only,ver,receipt,'Build')
  assert r.returncode!=0 and 'requires the Unreal Engine installation folder' in r.stdout
  assert not (project_only/'Plugins').exists()
  print(f'PASS {ver}: build requires explicit engine path')
  r=run(None,project_only,ver,receipt)
  assert r.returncode==0 and 'engine compatibility could not be verified' in r.stdout,(r.stdout,r.stderr)
  assert (project_only/'Plugins/GitSourceControl'/dll).read_bytes()==(actual/dll).read_bytes()
  print(f'PASS {ver}: precompiled project-only install with unverified engine')
  manifest.write_text(json.dumps({'InstallationList':[{'AppName':'UE_'+'.'.join(ver.split('.')[:2]),'InstallLocation':str(engine)}]}))
  r=run(None,project_only,ver,receipt)
  assert r.returncode==0 and 'Verified engine BuildId' in r.stdout,(r.stdout,r.stderr)
  print(f'PASS {ver}: discovery verifies matching engine without path')
  modules.write_text(json.dumps({'BuildId':'incompatible'}))
  r=run(None,project_only,ver,receipt)
  assert r.returncode!=0 and 'BuildId mismatch' in r.stdout,(r.stdout,r.stderr)
  modules.write_text(json.dumps({'BuildId':bid}))
  manifest.write_text(json.dumps({'InstallationList':[]}))
  print(f'PASS {ver}: discovery detects incompatible engine without path')
  (dest/'keep.txt').write_text('previous plugin')
  modules.write_text(json.dumps({'BuildId':'incompatible'}))
  r=run(engine,project,ver,receipt)
  assert r.returncode!=0 and 'BuildId mismatch' in r.stdout and (dest/'keep.txt').exists()
  print(f'PASS {ver}: mismatched BuildId rejected, previous plugin preserved')
  modules.write_text(json.dumps({'BuildId':bid}))
  other='5.9.0' if ver=='5.8.4' else '5.8.4'
  version.write_text(json.dumps(dict(MajorVersion=5,MinorVersion=int(other.split('.')[1]),PatchVersion=int(other.split('.')[2]))))
  r=run(engine,project,ver,receipt)
  assert r.returncode!=0 and 'Selected UE' in r.stdout and (dest/'keep.txt').exists()
  print(f'PASS {ver}: explicit wrong-version selection rejected')
  version.write_text(json.dumps(dict(MajorVersion=major,MinorVersion=minor,PatchVersion=patch)))
  r=run(engine,project,ver,receipt)
  assert r.returncode==0,(r.stdout,r.stderr)
  backup=list((project/'Saved/GitSourceControlBackups').glob('*/keep.txt'))
  assert len(backup)==1 and backup[0].read_text()=='previous plugin' and not (dest/'keep.txt').exists()
  print(f'PASS {ver}: safe update backup')
  (dest/'keep.txt').write_text('installed')
  r=run(engine,project,ver,receipt,'Build')
  assert r.returncode!=0 and 'AutomationTool is missing' in r.stdout and (dest/'keep.txt').exists()
  print(f'PASS {ver}: source build requires UAT')
  if os.name!='nt':
   uat=engine/'Engine/Build/BatchFiles/RunUAT.bat'; uat.parent.mkdir()
   uat.write_text('#!/bin/sh\nexit 42\n'); uat.chmod(0o755)
   r=run(engine,project,ver,receipt,'Build')
   assert r.returncode!=0 and 'exit code 42' in r.stdout and (dest/'keep.txt').exists(),(r.stdout,r.stderr)
   print(f'PASS {ver}: failed build preserves plugin')
   uat.write_text('#!/bin/sh\nfor arg in "$@"; do case "$arg" in -Package=*) out="${arg#-Package=}" ;; -Plugin=*) plugin="${arg#-Plugin=}" ;; esac; done\ncase "$plugin" in *'+ver+'/SourcePlugin/*) ;; *) exit 44;; esac\nmkdir -p "$out"\ncp -R '+shlex.quote(str(actual))+'/. "$out"/\n')
   r=run(engine,project,ver,receipt,'Build')
   assert r.returncode==0,(r.stdout,r.stderr)
   assert not (dest/'keep.txt').exists()
   b=next(line.split('Build package retained at: ',1)[1] for line in r.stdout.splitlines() if 'Build package retained at: ' in line)
   build_package=Path(b.strip())
   if build_package.parent.name.startswith('UEGitPush_'): shutil.rmtree(build_package.parent)
   print(f'PASS {ver}: correct version source build staging (mock UAT)')
print('ALL 28 INTEGRATION TESTS PASSED')
