# Both the real installer and the legacy junction are confined to a fresh hosted VM.
param([ValidateSet('legacy','control','migrated')][string]$Mode)
$ErrorActionPreference = 'Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') { throw 'Hosted Windows only' }
$root = Join-Path $env:RUNNER_TEMP ('same-path-' + [guid]::NewGuid())
New-Item -ItemType Directory $root | Out-Null
$target = Join-Path $root 'DSH'
$resources = Join-Path $target 'resources'
$runtime = Join-Path $resources 'runtime'
$link = Join-Path $resources 'app/runtime'
$exe = Join-Path $target 'DeepSeek Harness.exe'
$env:DSH_HOME = Join-Path $root 'profile'
function Install-Signed([string]$Version,[string]$Channel,[string]$Hash,[string]$Flags) {
    $file = Join-Path $root "$Version.exe"
    curl.exe -fsSL --retry 2 --max-time 300 -o $file "https://download.deepseek.com/dsh-desk/bin/win-x64/${Channel}deepseek-harness-$Version-win-x64.exe"
    if ($LASTEXITCODE -or (Get-FileHash $file).Hash -ne $Hash) { throw "Incorrect installer digest $Version" }
    $sig = Get-AuthenticodeSignature $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Hangzhou DeepSeek Artificial Intelligence Co., Ltd.') { throw 'Unexpected signer' }
    $proc = Start-Process $file -ArgumentList ("${Flags}/S /D=" + $target) -Wait -PassThru
    if ($proc.ExitCode -ne 0 -or (Get-Item $exe).VersionInfo.FileVersion -ne $Version) { throw "Installer failed $Version" }
}
Install-Signed '0.2.2-rc.5' '' '013e28bc8c714749331308386d814108336851914d243aa6bcfd14de1ab30923' ''
node --input-type=module -e @'
import fs from 'node:fs';
import path from 'node:path';
import {extractAsar,overlayAsarUnpacked,verifyStagedAsar} from './lib/extract-asar.js';
const root = process.argv[1];
const archive = path.join(root,'app.asar'), app = path.join(root,'app');
extractAsar(archive,app);
overlayAsarUnpacked(archive,app);
verifyStagedAsar(archive,app);
fs.renameSync(archive,archive+'.qa-backup');
'@ $resources
if ($LASTEXITCODE) { throw 'Extraction failed' }
if (!(Test-Path (Join-Path $runtime 'primary-runtime/dependencies/pnpm/bin/pnpm.mjs'))) { throw 'Missing original pnpm' }
if ($Mode -ne 'control') {
    New-Item -ItemType Junction -Path $link -Target $runtime | Out-Null
    if ((Get-Item $link).LinkType -ne 'Junction' -or (Get-Item $link).Target -ne $runtime) { throw 'Unexpected link' }
}
if ($Mode -eq 'migrated') {
    $archive = npm pack --ignore-scripts --silent --pack-destination $root
    if ($LASTEXITCODE) { throw 'Pack failed' }
    node --input-type=module -e @'
import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {checkDesktopCli} from './lib/desktop-pnpm.js';
import {ensureAppRuntimeLink,prepareWindowsUpgrade} from './lib/desktop-runtime.mjs';
const [resources,exe,tgz] = process.argv.slice(1);
const cli = path.join(resources,'app/dsh/node_modules/@deepseek-ai/dsh-desktop-host/lib/cli.js');
const link = path.join(resources,'app/runtime');
assert.equal(checkDesktopCli(cli),'0.2.2-rc.5');
prepareWindowsUpgrade(resources);
assert.equal(fs.lstatSync(link,{throwIfNoEntry:false}),undefined);
assert.equal(ensureAppRuntimeLink(resources).already,true);
assert.equal(checkDesktopCli(cli),'0.2.2-rc.5');
const profile = path.join(process.env.DSH_HOME,'profiles/desktop');
fs.mkdirSync(profile,{recursive:true});
fs.writeFileSync(path.join(profile,'package.json'),JSON.stringify({name:'dsh-profile-desktop',private:true,dependencies:{},dsh:{profile:{bundles:[]}}}));
fs.writeFileSync(path.join(profile,'pnpm-workspace.yaml'),'packages:\n  - .\n\nnodeLinker: hoisted\nautoInstallPeers: false\n');
fs.writeFileSync(path.join(profile,'cordis.patch.yml'),'[]\n');
execFileSync(exe,['--expose-internals',cli,'plugin','--profile','desktop','add',tgz],{
  cwd:profile,stdio:'inherit',timeout:180000,env:{...process.env,ELECTRON_RUN_AS_NODE:'1',DSH_PROFILE:'desktop'}
});
assert(fs.statSync(path.join(profile,'node_modules/dsh-purge-community/lib/index.js')).isFile());
assert.equal(fs.lstatSync(link,{throwIfNoEntry:false}),undefined);
console.log('PASS: CLI installed local package using the sibling runtime, no app/runtime link');
'@ $resources $exe (Join-Path $root $archive)
    if ($LASTEXITCODE) { throw 'Migration verification failed' }
}
Write-Output "Before: mode=$Mode junction=$(Test-Path $link) runtime=$(@(Get-ChildItem $runtime -Recurse -File).Count)"
Install-Signed '0.3.0-rc.1' 'stable/' 'e0e8f12f07121ea5205a31ae396bb527f26d1f6792480dcdaca32029b766ff14' '--updated '
$count = @(Get-ChildItem $runtime -Recurse -File).Count
$pnpm = Test-Path (Join-Path $runtime 'primary-runtime/dependencies/pnpm/bin/pnpm.mjs')
Write-Output "After: mode=$Mode rc.5 -> 0.3.0-rc.1 runtime=$count pnpm=$pnpm"
if ($Mode -ne 'legacy' -and (!$pnpm -or $count -lt 6000)) { throw 'New runtime is incomplete' }
