@echo off
rem CODER sandbox launcher (Windows counterpart of launchers/opencode-sandbox-coder)
setlocal EnableExtensions EnableDelayedExpansion

rem -- Config --
set "CONFIG_DIR=%USERPROFILE%\.config\opencode-sandbox"
set "IMAGE_NAME=alpertk0/opencode-sandbox-coder"
if not defined GRAPHIFY_AUTO_INIT set "GRAPHIFY_AUTO_INIT=2"

rem -- Argument parsing: [--path project-dir] [opencode args...]
rem    --path defaults to the current directory.
rem    All remaining args are forwarded verbatim to opencode.
set "PROJECT_PATH="
set "OPENCODE_ARGS="
:parse_args
if "%~1"=="" goto :parse_done
if /I "%~1"=="--path" (
    set "PROJECT_PATH=%~2"
    shift
    shift
    goto :parse_args
)
if defined OPENCODE_ARGS (
    set "OPENCODE_ARGS=%OPENCODE_ARGS% %~1"
) else (
    set "OPENCODE_ARGS=%~1"
)
shift
goto :parse_args
:parse_done

rem -- Project detection: --path defaults to current directory --
set "ARG=%PROJECT_PATH%"
if "%ARG%"=="" set "ARG=%CD%"
pushd "%ARG%" 2>nul || goto :bad_dir
set "PROJECT_DIR=%CD%"
popd
for %%I in ("%PROJECT_DIR%") do set "PROJECT_NAME=%%~nxI"

rem -- Docker-safe container name: invalid chars to '-', leading letter/digit forced, capped at 64 --
set "OC_PROJECT_NAME=%PROJECT_NAME%"
set "OC_PREFIX=opencode-sandbox-coder"
set "OC_SUFFIX=%RANDOM%"
for /f "usebackq delims=" %%N in (`powershell -NoProfile -Command "$n=$env:OC_PROJECT_NAME -replace '[^a-zA-Z0-9_.-]','-'; if($n -notmatch '^[a-zA-Z0-9]'){$n='x'+$n}; $c=$env:OC_PREFIX+'-'+$n+'-'+$env:OC_SUFFIX; if($c.Length -gt 64){$c=$c.Substring(0,64)}; Write-Output $c"`) do set "CONTAINER_NAME=%%N"

rem -- Project hash (first 12 hex chars of SHA-256 of the directory path) --
set "OC_PROJECT_DIR=%PROJECT_DIR%"
for /f "usebackq delims=" %%H in (`powershell -NoProfile -Command "[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($env:OC_PROJECT_DIR))).Replace('-','').ToLower().Substring(0,12)"`) do set "PROJECT_HASH=%%H"

set "OPENCODE_LOCAL_DIR=%USERPROFILE%\.local\share\opencode-sandbox\state\%PROJECT_NAME%-%PROJECT_HASH%"
if defined OPENCODE_SANDBOX_STATE_DIR set "OPENCODE_LOCAL_DIR=%OPENCODE_SANDBOX_STATE_DIR%\%PROJECT_NAME%-%PROJECT_HASH%"

rem -- State dir (SKIP, POSIX-only: mkdir -m 700 and chown ownership fix-up) --
if not exist "%OPENCODE_LOCAL_DIR%\" mkdir "%OPENCODE_LOCAL_DIR%"

rem -- API key resolution: env, else saved .env in config dir, else warn and continue --
if not defined OPENCODE_API_KEY if exist "%CONFIG_DIR%\.env" call :read_saved_key
if not defined OPENCODE_API_KEY 1>&2 echo Warning: OPENCODE_API_KEY not set [env or %CONFIG_DIR%\.env]; continuing without it.

rem -- Extra env vars: forward every other KEY=VALUE pair from .env --
set "EXTRA_ENV="
if exist "%CONFIG_DIR%\.env" call :collect_extra_env

rem -- Conditional host config mounts (only mount what exists on host) --
set "MOUNTS="
if exist "%CONFIG_DIR%\opencode.json" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\opencode.json:/host/opencode.json:ro""
if exist "%CONFIG_DIR%\opencode.jsonc" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\opencode.jsonc:/host/opencode.jsonc:ro""
if exist "%CONFIG_DIR%\AGENTS.md" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\AGENTS.md:/host/AGENTS.md:ro""
if exist "%CONFIG_DIR%\agents\" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\agents:/host/agents:ro""
if exist "%CONFIG_DIR%\skills\" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\skills:/host/skills:ro""
if exist "%CONFIG_DIR%\command\" set "MOUNTS=%MOUNTS% -v "%CONFIG_DIR%\command:/host/command:ro""
if exist "%USERPROFILE%\.m2\" set "MOUNTS=%MOUNTS% -v "%USERPROFILE%\.m2:/tmp/opencode-home/.m2:rw""

rem -- Run --
rem POSIX TTY detection ([ -t 0 ]) has no cmd equivalent; -it is always passed.
rem --user 1000:1000 and tmpfs uid/gid are assumptions (no Windows uid/gid).
if not defined OPENCODE_API_KEY set "OPENCODE_API_KEY="

set "TTY_FLAG=-it"
if defined OPENCODE_ARGS (
    set "OPENCODE_CMD=%OPENCODE_ARGS%"
    set "TTY_FLAG="
) else (
    set "OPENCODE_CMD=/sandbox/%PROJECT_NAME%"
)

docker run --rm %TTY_FLAG% ^
  --name "%CONTAINER_NAME%" ^
  --init ^
  -w "/sandbox/%PROJECT_NAME%" ^
  -v "%PROJECT_DIR%:/sandbox/%PROJECT_NAME%" ^
  --tmpfs "/tmp/opencode-home:exec,uid=1000,gid=1000,mode=700" ^
  %MOUNTS% ^
  -v "%OPENCODE_LOCAL_DIR%:/tmp/opencode-home/.local:rw" ^
  --add-host=host.docker.internal:host-gateway ^
  --user 1000:1000 ^
  -e "OPENCODE_API_KEY=%OPENCODE_API_KEY%" ^
  -e "GRAPHIFY_AUTO_INIT=%GRAPHIFY_AUTO_INIT%" ^
  %EXTRA_ENV% ^
  --cap-drop=ALL ^
  --security-opt=no-new-privileges ^
  "%IMAGE_NAME%" ^
  %OPENCODE_CMD%
set "RC=%ERRORLEVEL%"

echo.
echo -- sandbox session ended --
echo   Image:   %IMAGE_NAME%
exit /b %RC%

:read_saved_key
for /f "usebackq tokens=1,* delims==" %%A in ("%CONFIG_DIR%\.env") do if "%%A"=="OPENCODE_API_KEY" if not "%%B"=="" if not defined OPENCODE_API_KEY set "OPENCODE_API_KEY=%%B"
exit /b 0

:collect_extra_env
rem -- Collect every other KEY=VALUE from .env as -e "KEY=VALUE" tokens --
rem    Host environment wins over the file value. NOTE: values containing
rem    " or % are not supported.
set "OC_ENV_FILE=%CONFIG_DIR%\.env"
rem for /f keeps a trailing CR on the last token of CRLF files; probe once
rem whether the file uses CR line endings (the installer writes CRLF).
set "OC_CRLF="
for /f "usebackq delims=" %%C in (`powershell -NoProfile -Command "if ([IO.File]::ReadAllBytes($env:OC_ENV_FILE) -contains 13) { Write-Output 'CRLF' }"`) do set "OC_CRLF=%%C"
set "EXTRA_ENV="
for /f "usebackq tokens=1,* delims==" %%A in ("%CONFIG_DIR%\.env") do (
    set "OC_KEY=%%A"
    set "OC_VAL=%%B"
    set "OC_BAD="
    if not defined OC_KEY set "OC_BAD=1"
    if not defined OC_VAL set "OC_BAD=1"
    if "!OC_KEY:~0,1!"=="#" set "OC_BAD=1"
    set "OC_NOSPC=!OC_KEY: =!"
    if not "!OC_NOSPC!"=="!OC_KEY!" set "OC_BAD=1"
    for %%D in (0 1 2 3 4 5 6 7 8 9) do if "!OC_KEY:~0,1!"=="%%D" set "OC_BAD=1"
    if not defined OC_BAD if not "%%A"=="OPENCODE_API_KEY" if not "%%A"=="GRAPHIFY_AUTO_INIT" call :add_extra_env "%%A" "%%B"
)
exit /b 0

:add_extra_env
rem -- Append one -e "KEY=VALUE" token; host environment value wins --
set "OC_KEY=%~1"
set "OC_VAL=%~2"
if defined OC_CRLF set "OC_VAL=!OC_VAL:~0,-1!"
set "OC_IND=%OC_KEY%"
call set "OC_HV=%%%OC_IND%%%"
if not "!OC_HV!"=="" set "OC_VAL=!OC_HV!"
set "EXTRA_ENV=!EXTRA_ENV! -e "!OC_KEY!=!OC_VAL!""
exit /b 0

:bad_dir
1>&2 echo Usage: %~nx0 [--path project-dir] [opencode args...]
1>&2 echo Error: project directory "%ARG%" does not exist or is not a directory.
exit /b 1
