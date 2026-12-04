@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul

echo ============================================================
echo   VOYAH H53 MicroScenes Unlock (BU03 / Energy Mode)
echo ============================================================
echo.

set "HERE=%~dp0"
if "%HERE:~-1%"=="\" set "HERE=%HERE:~0,-1%"

REM --- Optional -s SERIAL ---
set "ADB_SERIAL="
set "EXTRA_ARGS="
:parse_args
if "%~1"=="" goto args_done
if /I "%~1"=="-s" (
    set "ADB_SERIAL=-s %~2"
    shift
    shift
    goto parse_args
)
set "EXTRA_ARGS=!EXTRA_ARGS! %~1"
shift
goto parse_args
:args_done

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
    echo Скачайте Android Platform Tools и распакуйте adb.exe + dll в папку со скриптом:
    echo   https://developer.android.com/tools/releases/platform-tools
    echo.
    pause
    exit /b 1
)

REM --- Find Python 3 ---
set "PY_BIN="
py -3 --version >nul 2>&1
if not errorlevel 1 set "PY_BIN=py -3"
if not defined PY_BIN (
    python --version >nul 2>&1
    if not errorlevel 1 set "PY_BIN=python"
)
if not defined PY_BIN (
    python3 --version >nul 2>&1
    if not errorlevel 1 set "PY_BIN=python3"
)
if not defined PY_BIN (
    echo [ERROR] Python 3 не найден!
    echo Установите Python 3 с https://www.python.org/downloads/
    echo ВАЖНО: при установке поставьте галочку "Add python.exe to PATH".
    echo.
    pause
    exit /b 1
)

REM --- Check ADB connection ---
echo [0/5] Проверка подключения ГУ по ADB...
"%ADB_BIN%" %ADB_SERIAL% get-state >nul 2>&1
if errorlevel 1 (
    echo [ERROR] ГУ не найдено по ADB!
    echo Проверьте USB-кабель и убедитесь, что ADB включён на машине.
    echo.
    "%ADB_BIN%" devices
    echo.
    pause
    exit /b 1
)

set "PKG=com.voyah_invent.scenario"
set "DB=/data/user/0/%PKG%/files/sceneengine.db"
set "POLICY_PATH=/mnt/vendor/persist/xdja_idps/data/update/policy/new_policy"
set "POLICY_BAK=/data/local/tmp/orig_idps_policy.bak"
set "TEMP_POLICY=%HERE%\tools\temp_root_policy.tar.gz"
set "ROOT_MODE="
set "WE_ENABLED_ROOT="
set "ORIG_ENFORCE="

REM --- Auto-detect or temporarily acquire root ---
"%ADB_BIN%" %ADB_SERIAL% shell id 2>nul | findstr /C:"uid=0(" >nul
if not errorlevel 1 (
    set "ROOT_MODE=native"
)
if not defined ROOT_MODE (
    "%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c 'id'" 2>nul | findstr /C:"uid=0(" >nul
    if not errorlevel 1 set "ROOT_MODE=su"
)
if not defined ROOT_MODE (
    "%ADB_BIN%" %ADB_SERIAL% shell "[ -f /data/local/voyahmods/toggle_adb_root.sh ] && echo OK" 2>nul | findstr /C:"OK" >nul
    if not errorlevel 1 (
        echo       Временно включаем ADB root через toggle_adb_root.sh...
        "%ADB_BIN%" %ADB_SERIAL% shell "sh /data/local/voyahmods/toggle_adb_root.sh on" >nul 2>&1
        timeout /t 3 /nobreak >nul
        "%ADB_BIN%" %ADB_SERIAL% shell id 2>nul | findstr /C:"uid=0(" >nul
        if not errorlevel 1 (
            set "ROOT_MODE=native"
            set "WE_ENABLED_ROOT=toggle"
        )
    )
)
if not defined ROOT_MODE (
    if not exist "%TEMP_POLICY%" (
        echo [ERROR] Не найден файл временной политики: %TEMP_POLICY%
        pause
        exit /b 1
    )
    echo       Получаем временный root через одноразовую политику XDJA IDPS...
    "%ADB_BIN%" %ADB_SERIAL% shell "if [ -f %POLICY_PATH% ]; then cp %POLICY_PATH% %POLICY_BAK% 2>/dev/null || true; fi" >nul 2>&1
    "%ADB_BIN%" %ADB_SERIAL% push "%TEMP_POLICY%" /data/local/tmp/temp_root_policy.tar.gz >nul
    "%ADB_BIN%" %ADB_SERIAL% shell "cp /data/local/tmp/temp_root_policy.tar.gz %POLICY_PATH% && chmod 0644 %POLICY_PATH% && setprop ctl.restart xdja_idps" >nul 2>&1
    for %%N in (1 2 3 4 5 6) do (
        if not defined ROOT_MODE (
            timeout /t 1 /nobreak >nul
            "%ADB_BIN%" %ADB_SERIAL% shell id 2>nul | findstr /C:"uid=0(" >nul
            if not errorlevel 1 (
                set "ROOT_MODE=native"
                set "WE_ENABLED_ROOT=temp_idps"
            )
        )
    )
)
if not defined ROOT_MODE (
    echo [ERROR] Не удалось получить временный root-доступ на ГУ.
    echo Убедитесь, что машина включена и ADB подключён стабильно.
    echo.
    pause
    exit /b 1
)
echo       Root-режим: %ROOT_MODE%

if not exist "%HERE%\backups" mkdir "%HERE%\backups"
for /f %%I in ('%PY_BIN% -c "import datetime; print(datetime.datetime.now().strftime('%%Y%%m%%d-%%H%%M%%S'))"') do set "TS=%%I"
set "BAK_FILE=%HERE%\backups\sceneengine.db.%TS%.bak"
set "WORK_FILE=%HERE%\backups\work.%TS%.db"

REM --- Read original SELinux mode ---
set "ORIG_ENFORCE=Enforcing"
if "%ROOT_MODE%"=="native" (
    for /f "usebackq delims=" %%E in (`"%ADB_BIN%" %ADB_SERIAL% shell getenforce`) do set "ORIG_ENFORCE=%%E"
) else (
    for /f "usebackq delims=" %%E in (`"%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c getenforce"`) do set "ORIG_ENFORCE=%%E"
)
set "ORIG_ENFORCE=%ORIG_ENFORCE: =%"

echo [1/5] Делаем резервную копию sceneengine.db ^(SELinux: %ORIG_ENFORCE%^)...
call :run_root "setenforce 0; cp %DB% /data/local/tmp/se.db.pull && chmod 644 /data/local/tmp/se.db.pull" >nul
if errorlevel 1 goto fail_restore
"%ADB_BIN%" %ADB_SERIAL% pull /data/local/tmp/se.db.pull "%BAK_FILE%" >nul
if errorlevel 1 goto fail_restore
copy /Y "%BAK_FILE%" "%WORK_FILE%" >nul

echo [2/5] Патчим базу данных микросцен...
%PY_BIN% "%HERE%\patch_sceneengine_db.py" --no-backup %EXTRA_ARGS% "%WORK_FILE%"
if errorlevel 1 goto fail_restore

echo [3/5] Загружаем обновлённую базу и восстанавливаем права...
"%ADB_BIN%" %ADB_SERIAL% push "%WORK_FILE%" /data/local/tmp/se.db.push >nul
if errorlevel 1 goto fail_restore
call :run_root "am force-stop %PKG%; sleep 1; setenforce 0; cp /data/local/tmp/se.db.push %DB% && rm -f %DB%-wal %DB%-shm %DB%-journal && chown system:system %DB% && chmod 600 %DB% && chcon u:object_r:system_app_data_file:s0 %DB% && rm -f /data/local/tmp/se.db.*" >nul
if errorlevel 1 goto fail_restore
if /I "%ORIG_ENFORCE%"=="Enforcing" call :run_root "setenforce 1" >nul
del /Q "%WORK_FILE%" >nul 2>&1

echo [4/5] Перезапускаем сервис микросцен ^(ждём ~20 сек^)...
"%ADB_BIN%" %ADB_SERIAL% shell logcat -c >nul 2>&1
call :run_root "am startservice %PKG%/.service.ScenarioService" >nul
timeout /t 20 /nobreak >nul

echo [5/5] Проверяем результат по logcat...
"%ADB_BIN%" %ADB_SERIAL% shell logcat -d > "%HERE%\backups\last_logcat.tmp" 2>nul
%PY_BIN% -c "import sys; txt=open(sys.argv[1], encoding='utf-8', errors='replace').read(); ok='available skill [能源模式](42485)' in txt; local='now use local skilllist' in txt; print('      DB mode:', 'local (OK)' if local else 'check log'); sys.exit(0 if ok else 1)" "%HERE%\backups\last_logcat.tmp"
set "VERIFY_RC=%ERRORLEVEL%"
del /Q "%HERE%\backups\last_logcat.tmp" >nul 2>&1

call :cleanup_root

echo.
if "%VERIFY_RC%"=="0" (
    echo ============================================================
    echo   ГОТОВО! Режим энергии ^(42485^) и топливные функции открыты!
    echo   Резервная копия сохранена в:
    echo   %BAK_FILE%
    echo ============================================================
) else (
    echo [WARN] Скилл 42485 не найден в логах запуска.
    echo Проверьте в приложении микросцен ^(Действие -^> Вождение -^> Режим энергии^).
    echo При необходимости откат: rollback_microscenes.bat
)
echo.
pause
exit /b %VERIFY_RC%

:fail_restore
if /I "%ORIG_ENFORCE%"=="Enforcing" call :run_root "setenforce 1" >nul 2>&1
if exist "%WORK_FILE%" del /Q "%WORK_FILE%" >nul 2>&1
call :cleanup_root
echo.
echo [ERROR] Произошла ошибка. Оригинальная база на ГУ не повреждена.
echo.
pause
exit /b 1

:cleanup_root
if "%WE_ENABLED_ROOT%"=="temp_idps" (
    echo [*] Отключаем временный root и возвращаем безопасный режим ADB...
    call :run_root "if [ -f %POLICY_BAK% ]; then mv -f %POLICY_BAK% %POLICY_PATH% && chmod 0644 %POLICY_PATH%; else rm -f %POLICY_PATH%; fi; rm -f /data/local/tmp/temp_root_policy.tar.gz" >nul 2>&1
    call :run_root "printf '\x30' | dd of=/dev/__properties__/u:object_r:exported2_default_prop:s0 bs=1 seek=6896 count=1 conv=notrunc 2>/dev/null; printf '\x31' | dd of=/dev/__properties__/u:object_r:exported_secure_prop:s0 bs=1 seek=460 count=1 conv=notrunc 2>/dev/null; setprop service.adb.root 0; setprop ctl.restart adbd" >nul 2>&1
)
if "%WE_ENABLED_ROOT%"=="toggle" (
    echo [*] Отключаем временный ADB root...
    "%ADB_BIN%" %ADB_SERIAL% shell "sh /data/local/voyahmods/toggle_adb_root.sh off" >nul 2>&1
)
exit /b 0

:run_root
if "%ROOT_MODE%"=="native" (
    "%ADB_BIN%" %ADB_SERIAL% shell "%~1"
) else (
    "%ADB_BIN%" %ADB_SERIAL% shell "su 0,shell sh -p -c '%~1'"
)
exit /b %ERRORLEVEL%
