param([string]$Kind = "x64", [string]$To = "dist-windows")
$ErrorActionPreference = "Stop"
$PSNativeCommandUseErrorActionPreference = $true
Set-Location (Split-Path $PSScriptRoot)
if (Test-Path $To) { throw "$To is already there. Move it away first." }
$app = Join-Path $To "Eevee"
dotnet publish windows/App/Eevee.csproj -c Release -r "win-$Kind" "-p:Platform=$Kind" -p:DebugType=none -o $app

$wanted = (Get-Content brain/.python-version).Trim()
$system = if ($Kind -eq "ARM64") { "aarch64" } else { "x86_64" }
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
Copy-Item app/Resources/Licences.txt $app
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

$left = Get-ChildItem $app -Recurse -File | Where-Object { $_.Extension -in ".pdb", ".lib" }
$left | Remove-Item -Force
$version = (Get-Item (Join-Path $app "Eevee.exe")).VersionInfo.ProductVersion.Split("+")[0]
$zip = Join-Path $To "Eevee-$version-Windows-$Kind.zip"
tar -a -cf $zip -C $To Eevee
"{0}: {1:N0} MB unpacked, {2:N0} MB to download" -f (Split-Path $zip -Leaf), ((Get-ChildItem $app -Recurse -File | Measure-Object Length -Sum).Sum / 1MB), ((Get-Item $zip).Length / 1MB)
