@echo off
setlocal DisableDelayedExpansion
set "SANDBOX_INSTALL_SELF=%~f0"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; try { $text=[IO.File]::ReadAllText($env:SANDBOX_INSTALL_SELF); $marker='#==POWERSHELL_PAYLOAD==#'; $pos=$text.LastIndexOf($marker); if($pos -lt 0){throw 'Embedded script not found'}; & ([scriptblock]::Create($text.Substring($pos+$marker.Length))) } catch { Write-Host $_ -ForegroundColor Red; exit 1 }"
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
  echo.
  echo Kurulum hata ile sonlandi. Hata kodu: %RESULT%
  pause
)
exit /b %RESULT%
#==POWERSHELL_PAYLOAD==#
$ErrorActionPreference = 'Stop'

# Set full Artifactory image references here (without https://).
$BASE_IMAGE_URL = 'alpertk0/opencode-sandbox-base:latest'
$CODER_IMAGE_URL = 'alpertk0/opencode-sandbox-coder:latest'

$ScriptDir = Split-Path -Parent $env:SANDBOX_INSTALL_SELF
$ConfigDir = if ($env:SANDBOX_CONFIG_DIR) { [IO.Path]::GetFullPath($env:SANDBOX_CONFIG_DIR) } else { Join-Path $env:USERPROFILE '.config\opencode-sandbox' }
$EnvFile = Join-Path $ConfigDir '.env'
$BinDir = Join-Path $env:USERPROFILE '.local\bin'
$Utf8 = New-Object System.Text.UTF8Encoding($false)

function Ensure-Directory([string]$Path) {
    [IO.Directory]::CreateDirectory($Path) | Out-Null
}
function Seed-File([string]$Path, [string]$Content) {
    if (Test-Path -LiteralPath $Path) { Write-Host "Mevcut, atlandi: $Path"; return }
    [IO.File]::WriteAllText($Path, $Content, $Utf8)
    Write-Host "Olusturuldu: $Path"
}
function Seed-GlobalConfig {
    Ensure-Directory (Join-Path $ConfigDir 'agents')
    Ensure-Directory (Join-Path $ConfigDir 'skills\example-skill')
    Seed-File (Join-Path $ConfigDir 'opencode.jsonc') @'
{
  "$schema": "https://opencode.ai",
  "model": "local-provider/Qwen4-35b",
  "provider": {
    "local-provider": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Local Provider",
      "options": {
        "baseURL": "http://host.docker.internal:9005/v1",
        "apiKey": "${OPENCODE_API_KEY}"
      },
      "models": {
        "Qwen4-35b": {
          "name": "Qwen4-35b",
          "attachment": true,
          "modalities": {
            "input": ["text", "image"],
            "output": ["text"]
          },
          "limit": {
            "context": 200000,
            "output": 32000
          }
        }
      }
    }
  }
}
'@
    Seed-File (Join-Path $ConfigDir 'agents\example-agent.md') @'
---
name: example-agent
description: Example agent template seeded by install-sandbox. Disabled by default.
mode: subagent
disable: true
---

# Example Agent (template, DISABLED)

Seeded into ${SANDBOX_CONFIG_DIR}/agents/ so you can see where custom agents live.
Disabled via the 'disable: true' frontmatter field, so OpenCode will NOT activate it.
To make it an active agent, remove the 'disable: true' line and edit this body.
'@
    Seed-File (Join-Path $ConfigDir 'skills\example-skill\SKILL.md') @'
<!--
Example Skill (template, DISABLED). Seeded into ${SANDBOX_CONFIG_DIR}/skills/example-skill/.
Intentionally NOT active because this file has NO YAML frontmatter.
To enable it, replace the top with real frontmatter:

    ---
    name: example-skill
    description: One-line description of what this skill does
    ---

Then edit the body below with your skill's instructions/workflow.
-->

# Example Skill (template, DISABLED)

Replace this body with your skill's instructions. Add the frontmatter shown above
to activate this skill in your global sandbox configuration.
'@
}
function Handle-ApiKey {
    if ([Console]::IsInputRedirected) { Write-Host 'Etkilesimsiz calisma: API key girisi atlandi.'; return }
    $secure = Read-Host 'OpenCode API key (bos birakirsaniz mevcut deger korunur)' -AsSecureString
    $ptr = [IntPtr]::Zero
    try {
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        if (-not $key) { Write-Host 'Mevcut API key korundu.'; return }
        if ($key.Contains("`r") -or $key.Contains("`n")) { throw 'API key satir sonu iceremez.' }
        Ensure-Directory $ConfigDir
        # Restrict access before writing the secret (Windows equivalent of mode 600).
        $acl = New-Object System.Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true, $false)
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl.SetOwner($sid)
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($sid, 'FullControl', 'Allow')
        $acl.AddAccessRule($rule)
        $stream = [IO.File]::Open($EnvFile, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $stream.Dispose()
        Set-Acl -LiteralPath $EnvFile -AclObject $acl
        [IO.File]::WriteAllText($EnvFile, "OPENCODE_API_KEY=$key`r`n", $Utf8)
        $env:OPENCODE_API_KEY = $key
        Write-Host "API key guncellendi: $EnvFile"
        Write-Host "Ust terminaldeki ortam degiskeni degismedi; oradaki eski anahtar bu dosyayi gecersiz kilabilir."
    } finally {
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
        $key = $null
        $secure.Dispose()
    }
}
function Install-Launcher([string]$Variant) {
    $src = Join-Path $ScriptDir "launchers\opencode-sandbox-$Variant.cmd"
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { throw "Launcher bulunamadi: $src" }
    Ensure-Directory $BinDir
    Copy-Item -LiteralPath $src -Destination (Join-Path $BinDir 'opencode-sandbox.cmd') -Force
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $present = $false
    foreach ($entry in ($userPath -split ';')) {
        if ([Environment]::ExpandEnvironmentVariables($entry.Trim().Trim('"')).TrimEnd('\') -ieq $BinDir.TrimEnd('\')) { $present = $true; break }
    }
    if (-not $present) {
        $newPath = if ($userPath) { $userPath.TrimEnd(';') + ';' + $BinDir } else { $BinDir }
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Write-Host 'Kullanici PATH guncellendi. Yeni terminal acin; gerekirse oturumu yeniden acin.'
    }
    $env:Path = $env:Path + ';' + $BinDir
    Write-Host "Launcher kuruldu: $BinDir\opencode-sandbox.cmd"
}
# Full image references; authenticate beforehand with docker login <registry-host>.
function Pull-Image([string]$Variant) {
    if (-not (Get-Command docker.exe -ErrorAction SilentlyContinue)) { throw 'Docker bulunamadi.' }
    & docker.exe info *> $null
    if ($LASTEXITCODE -ne 0) { throw 'Docker calismiyor veya erisilemiyor.' }
    if ($Variant -eq 'base') {
        $image = $BASE_IMAGE_URL
        $target = 'opencode-sandbox-base:latest'
    } else {
        $image = $CODER_IMAGE_URL
        $target = 'opencode-sandbox:latest'
    }
    if (-not $image) { throw 'Once script basindaki BASE_IMAGE_URL / CODER_IMAGE_URL alanlarini doldurun.' }
    if (-not $image -or $image.StartsWith('-') -or $image.Contains('://') -or -not $image.Contains('/') -or $image -match '\s') {
        throw 'Gecersiz image: https:// olmadan registry/repository/image:tag girin.'
    }
    & docker.exe pull $image
    if ($LASTEXITCODE -ne 0) { throw 'Pull basarisiz. Image yolu, tag, yetki ve docker login durumunu kontrol edin.' }
    & docker.exe tag $image $target
    if ($LASTEXITCODE -ne 0) { throw 'Yerel tag olusturulamadi; launcher degistirilmedi.' }
    Write-Host "Image hazir: $image -> $target"
}

if ([Console]::IsInputRedirected) {
    Write-Host 'Etkilesimsiz calisma: menu ve launcher kurulumu atlandi.'
    Handle-ApiKey
    exit 0
}
while ($true) {
    Write-Host "`nSandbox Kur / Guncelle"
    Write-Host '1: Sandbox Temel Versiyon   (OpenCode)'
    Write-Host '2: Sandbox Kodlama Versiyon (OpenCode + Graphify + Serena + Memory)'
    Write-Host '3: API Key Guncelle'
    Write-Host '4: Global Ayar Klasorunu Ac'
    Write-Host '0: Cikis'
    $choice = Read-Host 'Secim'
    if ([string]::IsNullOrWhiteSpace($choice) -or $choice -eq '0') { break }
    try {
        switch ($choice) {
            '1' { Pull-Image 'base'; Seed-GlobalConfig; Install-Launcher 'base' }
            '2' { Pull-Image 'coder'; Seed-GlobalConfig; Install-Launcher 'coder' }
            '3' { Handle-ApiKey }
            '4' { Ensure-Directory $ConfigDir; Write-Host $ConfigDir; & explorer.exe $ConfigDir }
            default { Write-Host "Gecersiz secim: $choice" }
        }
    } catch { Write-Host "Hata: $($_.Exception.Message)" -ForegroundColor Red }
}
exit 0
