param([string]$Kind = "x64", [string]$To = "dist-windows", [switch]$Bare)
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
Set-Location (Split-Path $PSScriptRoot)
if (Test-Path $To) { throw "$To is already there. Move it away first." }
$app = Join-Path $To "Eevee"
dotnet publish windows/App/Eevee.csproj -c Release -r "win-$($Kind.ToLower())" "-p:Platform=$Kind" -p:DebugType=none -o $app

$wanted = (Get-Content brain/.python-version).Trim()
$system = "x86_64"
$name = "cpython-$wanted-windows-$system-none"
uv python install $name
$found = Split-Path (uv python find --managed-python --no-project $name)
$brain = Join-Path $app "brain"
$python = Join-Path $brain "python"
New-Item $brain -ItemType Directory | Out-Null
Copy-Item (Get-Item $found).ResolvedTarget $python -Recurse
foreach ($part in "include", "libs", "tcl", "Scripts", "share", "Lib/test", "Lib/idlelib", "Lib/tkinter", "Lib/turtledemo", "Lib/ensurepip", "Lib/EXTERNALLY-MANAGED") {
  $at = Join-Path $python $part
  if (Test-Path $at) { Remove-Item $at -Recurse -Force }
}
$list = Join-Path $To "requirements.txt"
uv export --project brain --quiet --frozen --no-dev --no-emit-project --format requirements-txt -o $list | Out-Null
uv pip install --quiet --python (Join-Path $python "python.exe") --link-mode copy --no-deps --require-hashes -r $list
Remove-Item $list
Copy-Item brain/eevee_brain $brain -Recurse
Set-Content (Join-Path $app "Licences.txt") ((Get-Content app/Resources/Licences.txt -Raw) + (Get-Content windows/Licences.txt -Raw)) -NoNewline
$sdk = (Select-String windows/App/Eevee.csproj -Pattern 'WindowsAppSDK.WinUI" Version="([^"]+)').Matches[0].Groups[1].Value
$packs = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME ".nuget/packages" }
Copy-Item (Join-Path $packs "microsoft.windowsappsdk.winui/$sdk/license.txt") (Join-Path $app "Windows App SDK licence.txt")

$ear = Join-Path $app "Ear"
$model = "sherpa-onnx-streaming-zipformer-en-kroko-2025-08-06"
$pack = Join-Path $To "ear.tar.bz2"
Invoke-WebRequest "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$model.tar.bz2" -OutFile $pack -MaximumRetryCount 3 -RetryIntervalSec 5
if ((Get-FileHash $pack).Hash -ne "c8676e5ff9ac2a85296e53ee0fd4d5fb1db6770e7a7647166eeafe349ade6834") { throw "The model that hears the name isn't the one that was checked." }
New-Item $ear -ItemType Directory | Out-Null
tar -xjf $pack -C $ear --strip-components 1 "$model/encoder.onnx" "$model/decoder.onnx" "$model/joiner.onnx" "$model/tokens.txt"
Remove-Item $pack
if ((Get-ChildItem $ear).Count -ne 4) { throw "The model that hears the name isn't complete." }
$packages = Join-Path $python "Lib/site-packages"
Get-ChildItem $packages -Filter "pip*" | Where-Object Name -match '^pip(-.*)?$' | Remove-Item -Recurse -Force
$scripts = Join-Path $python "Scripts"
if (Test-Path $scripts) { Remove-Item $scripts -Recurse -Force }
Get-ChildItem $brain -Recurse -Directory -Filter __pycache__ | Remove-Item -Recurse -Force

$exe = Resolve-Path (Join-Path $python "python.exe")
Push-Location $brain
& { $PSNativeCommandUseErrorActionPreference = $false; & $exe -W ignore -m compileall -q -f -j 4 --invalidation-mode unchecked-hash -s . -p brain eevee_brain python/Lib | Out-Null }
$env:PYTHONDONTWRITEBYTECODE = "1"; $env:PYTHONNOUSERSITE = "1"; $env:PYTHONUTF8 = "1"
& $exe -W ignore -c "import importlib, pkgutil, eevee_brain; [importlib.import_module('eevee_brain.' + m.name) for m in pkgutil.iter_modules(eevee_brain.__path__) if m.name != '__main__']; print('the packed brain loads')"
Pop-Location

$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$shared = Get-ChildItem (Join-Path $vs "VC\Redist\MSVC\*\$($Kind.ToLower())\Microsoft.VC*.CRT") -Directory | Sort-Object FullName | Select-Object -Last 1
if (-not $shared) { throw "Microsoft's C++ runtime wasn't found." }
Copy-Item (Join-Path $shared "*.dll") $app -Force
Copy-Item (Join-Path $shared "msvcp140*.dll") $python -Force

$left = Get-ChildItem $app -Recurse -File | Where-Object { $_.Extension -in ".pdb", ".lib" }
$left | Remove-Item -Force
$keys = "sk-ant-[A-Za-z0-9_-]{30,}", "sk-(proj|or|svcacct)-[A-Za-z0-9_-]{24,}", "gh[pousr]_[A-Za-z0-9]{36}", "GOCSPX-(?!made-up)[A-Za-z0-9_-]{20,}", "[0-9]{6,}-[a-z0-9]{32}\.apps\.googleusercontent\.com", "bb_(live|test)_[A-Za-z0-9_-]{16,}", "eevee[a-z0-9-]*\.(?!example\.)[a-z0-9-]+\.workers\.dev"
$odd = Get-ChildItem $app -Recurse -File | Where-Object { $raw = [Text.Encoding]::Latin1.GetString([IO.File]::ReadAllBytes($_.FullName)); $plain = $raw.Replace("`0", ""); $keys | Where-Object { $raw -cmatch $_ -or $plain -cmatch $_ } }
if ($odd) { $odd.FullName; throw "Somebody's key or address is in this build, so it wasn't kept." }
$version = (Get-Item (Join-Path $app "Eevee.exe")).VersionInfo.ProductVersion.Split("+")[0]
if ($Bare) { "Eevee is in $app"; exit 0 }
$inno = @((Get-Command iscc -ErrorAction SilentlyContinue).Source, "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 7\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $inno) { throw "Inno Setup is needed: winget install JRSoftware.InnoSetup" }
$whole = (Resolve-Path $To).Path
& $inno /Q "/DVersion=$version" "/DKind=$Kind" "/DSource=$whole\Eevee" "/DTo=$whole" windows/Installer.iss
$setup = Join-Path $To "Eevee-$version-Windows-$Kind.exe"
"{0}: {1:N0} MB unpacked, {2:N0} MB to download" -f (Split-Path $setup -Leaf), ((Get-ChildItem $app -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), ((Get-Item $setup).Length / 1MB)
if ($env:CI) {
  Get-ChildItem $app -Recurse -File | Group-Object { $r = [IO.Path]::GetRelativePath($app, $_.FullName); if ($r -match '^brain\\python\\Lib\\site-packages\\([^\\]+)') { "packages/$($Matches[1])" } elseif ($r -match '^(Ear|brain)\\') { $Matches[1] } else { $r } } |
    ForEach-Object { [pscustomobject]@{ MB = [math]::Round(($_.Group | Measure-Object Length -Sum).Sum / 1MB, 1); What = $_.Name } } | Sort-Object MB -Descending | Select-Object -First 40 | Format-Table -AutoSize | Out-String -Width 160
}
