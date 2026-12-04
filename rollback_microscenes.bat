@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul

echo ============================================================
echo   VOYAH H53 MicroScenes Rollback
echo ============================================================
echo.

set "HERE=%~dp0"
if "%HERE:~-1%"=="\" set "HERE=%HERE:~0,-1%"

REM --- Optional -s SERIAL and/or backup file path ---
set "ADB_SERIAL="
set "BAK_FILE="
:parse_args
if "%~1"=="" goto args_done
if /I "%~1"=="-s" (
    set "ADB_SERIAL=-s %~2"
    shift
    shift
    goto parse_args
)
set "BAK_FILE=%~1"
shift
goto parse_args
:args_done

REM --- Pick latest backup if none passed ---
if not defined BAK_FILE (
    for /f "delims=" %%F in ('dir /b /o-n "%HERE%\backups\sceneengine.db.*.bak" 2^>nul') do (
        if not defined BAK_FILE set "BAK_FILE=%HERE%\backups\%%F"
    )
)
if not defined BAK_FILE (
    echo [ERROR] Файл бэкапа не найден в папке backups\.
    echo Перетащите файл .bak на этот скрипт или передайте путь аргументом.
    echo.
    pause
    exit /b 1
)
if not exist "%BAK_FILE%" (
    echo [ERROR] Файл не найден: %BAK_FILE%
    echo.
    pause
    exit /b 1
)

REM --- Find adb.exe ---
set "ADB_BIN="
if exist "%HERE%\adb.exe" set "ADB_BIN=%HERE%\adb.exe"
if not defined ADB_BIN if exist "%HERE%\platform-tools\adb.exe" set "ADB_BIN=%HERE%\platform-tools\adb.exe"
if not defined ADB_BIN (
    where adb >nul 2>&1
    if not errorlevel 1 set "ADB_BIN=adb"
)
if not defined ADB_BIN (
    echo [ERROR] adb.exe не найден!
    echo Положите adb.exe рядом со скриптом или добавьте Android Platform Tools в PATH.
    echo.
    pause
    exit /b 1
)

REM --- Check ADB connection ---
"%ADB_BIN%" %ADB_SERIAL% get-state >nul 2>&1
if errorlevel 1 (
    echo [ERROR] ГУ не найдено по ADB! Проверьте USB-кабель.
    echo.
    pause
    exit /b 1
)

REM --- Detect root mode ---
set "ROOT_MODE="
"%ADB_BIN%" %ADB_SERIAL% shell id 2>nul | findstr /C:"uid=0(" >nul
if not errorlevel 1 (
    set "ROOT_MODE=native"
) else (
    "%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c 'id'" 2>nul | findstr /C:"uid=0(" >nul
    if not errorlevel 1 set "ROOT_MODE=su"
)
if not defined ROOT_MODE (
    echo [ERROR] Нет root-доступа на ГУ ^(ни adb root, ни su 0,shell^).
    echo.
    pause
    exit /b 1
)

set "PKG=com.voyah_invent.scenario"
set "DB=/data/user/0/%PKG%/files/sceneengine.db"

set "ORIG_ENFORCE=Enforcing"
if "%ROOT_MODE%"=="native" (
    for /f "usebackq delims=" %%E in (`"%ADB_BIN%" %ADB_SERIAL% shell getenforce`) do set "ORIG_ENFORCE=%%E"
) else (
    for /f "usebackq delims=" %%E in (`"%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c getenforce"`) do set "ORIG_ENFORCE=%%E"
)
set "ORIG_ENFORCE=%ORIG_ENFORCE: =%"

echo Восстанавливаем резервную копию:
echo   %BAK_FILE%
echo.

"%ADB_BIN%" %ADB_SERIAL% push "%BAK_FILE%" /data/local/tmp/se.db.push >nul
if errorlevel 1 goto fail
call :run_root "am force-stop %PKG%; sleep 1; setenforce 0; cp /data/local/tmp/se.db.push %DB% && rm -f %DB%-wal %DB%-shm %DB%-journal && chown system:system %DB% && chmod 600 %DB% && chcon u:object_r:system_app_data_file:s0 %DB% && rm -f /data/local/tmp/se.db.*" >nul
if errorlevel 1 goto fail
if /I "%ORIG_ENFORCE%"=="Enforcing" call :run_root "setenforce 1" >nul
call :run_root "am startservice %PKG%/.service.ScenarioService" >nul

echo ============================================================
echo   ГОТОВО! Резервная копия восстановлена, сервис перезапущен.
echo ============================================================
echo.
pause
exit /b 0

:fail
if /I "%ORIG_ENFORCE%"=="Enforcing" call :run_root "setenforce 1" >nul 2>&1
echo [ERROR] Не удалось восстановить резервную копию.
echo.
pause
exit /b 1

:run_root
if "%ROOT_MODE%"=="native" (
    "%ADB_BIN%" %ADB_SERIAL% shell "%~1"
) else (
    "%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c '%~1'"
)
exit /b %ERRORLEVEL%
