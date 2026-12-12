# Both the real installer and the legacy junction are confined to a fresh hosted VM.
param([ValidateSet('legacy','control')][string]$Mode)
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
if ($Mode -eq 'legacy') {
    New-Item -ItemType Junction -Path $link -Target $runtime | Out-Null
    if ((Get-Item $link).LinkType -ne 'Junction' -or (Get-Item $link).Target -ne $runtime) { throw 'Unexpected link' }
}
Write-Output "Before: mode=$Mode junction=$(Test-Path $link) runtime=$(@(Get-ChildItem $runtime -Recurse -File).Count)"
Install-Signed '0.3.0-rc.1' 'stable/' 'e0e8f12f07121ea5205a31ae396bb527f26d1f6792480dcdaca32029b766ff14' '--updated '
$count = @(Get-ChildItem $runtime -Recurse -File).Count
$pnpm = Test-Path (Join-Path $runtime 'primary-runtime/dependencies/pnpm/bin/pnpm.mjs')
Write-Output "After: mode=$Mode rc.5 -> 0.3.0-rc.1 runtime=$count pnpm=$pnpm"
if ($Mode -ne 'legacy' -and (!$pnpm -or $count -lt 6000)) { throw 'New runtime is incomplete' }
