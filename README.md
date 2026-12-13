# voyah-microscenes-unlock

Разблокировка скрытых PHEV-действий и условий в штатном приложении микросцен **VOYAH H53 (Passion)** (`com.voyah_invent.scenario`) — **без Frida, без модификации APK и без нарушения платформенной подписи VOYAH**.

---

## Простая инструкция (для новичков)

Всё делается **в один клик** с ноутбука на Windows (или Mac), подключённого к машине по USB.

### Что нужно заранее
1. На ГУ уже установлены **Микросцены** (например, через Passion NG или штатно на 60-й прошивке) и вы хотя бы один раз их открывали.
2. Есть **ADB-доступ по USB** (USB-кабель от ноутбука к USB-порту передачи данных в машине).

> Заранее ставить root **не нужно** — скрипт сам временно получит права на время правки `sceneengine.db` и автоматически отключит временный root после завершения (вернув ADB в безопасный режим).

### Шаги для Windows
1. **Скачайте этот репозиторий:** нажмите зелёную кнопку **Code → Download ZIP** и распакуйте архив в любую папку (например, `C:\voyah-unlock`).
2. **Установите Python 3** (если ещё не установлен): скачайте с [python.org/downloads](https://www.python.org/downloads/) и при установке **обязательно поставьте галочку «Add python.exe to PATH»**.
3. **Положите `adb.exe` рядом со скриптом** (если `adb` ещё не установлен в системе): скачайте [Android Platform Tools для Windows](https://developer.android.com/tools/releases/platform-tools) и распакуйте папку `platform-tools` внутрь `C:\voyah-unlock` (или просто скопируйте `adb.exe`, `AdbWinApi.dll`, `AdbWinUsbApi.dll` прямо рядом с `unlock_microscenes.bat`).
4. **Подключите ноутбук к машине по USB** (убедитесь, что ADB на ГУ включён).
5. **Дважды кликните `unlock_microscenes.bat`** и подождите ~25 секунд.
   - Скрипт сам сделает резервную копию базы в папку `backups\`, добавит скрытые функции, перезапустит микросцены и напишет **`ГОТОВО!`**.
6. Откройте на ГУ приложение **Микросцены** → создание/редактирование сцены → **Действие → Вождение** — там появится пункт **«Режим энергии»** (`能源模式`: Умный / EV / Топливо), а также лючок бензобака и условия по запасу хода / остатку топлива.

> **Как откатить назад:** просто дважды кликните `rollback_microscenes.bat` — он автоматически вернёт последний сохранённый бэкап из папки `backups\`.

### Шаги для macOS / Linux
```bash
chmod +x unlock_microscenes.sh rollback_microscenes.sh
./unlock_microscenes.sh
# откат:
./rollback_microscenes.sh
```

---

## Что именно разблокируется (флаг `BU03`)

| Skill ID | Тип | Категория | Название | Что делает |
|---|---|---|---|---|
| `42485` | Действие | Вождение (`驾驶`) | **能源模式 / Energy mode** | Переключение режима энергии: Умный (`0`) / EV (`1`) / Топливо (`2`) → `Driving.setDrvSocset` |
| `41988` | Действие | Двери (`门窗,车门`) | **油箱口盖 / Fuel tank cap** | Разблокировка лючка бензобака |
| `62214` | Условие | Вождение (`驾驶`) | **燃油续航 / Fuel range** | Запас хода на топливе (`<` / `=` / `>` 0–800 км) |
| `62215` | Условие | Вождение (`驾驶`) | **剩余油量 / Remaining oil** | Остаток топлива в баке (`<` / `=` / `>` 0–100%) |
| `62728` | Условие | Двери (`车门`) | **油箱盖 / Fuel tank cap** | Состояние лючка бензобака (открыт / закрыт) |

Проверено на живом автомобиле (**VOYAH H53 Passion PHEV**, прошивка 80, `com.voyah_invent.scenario` v2.0.9, `com.voyah_invent.valserver` v2.1.0): все 5 скиллов появляются в `available skill` и сохраняются после повторных перезапусков `ScenarioService` и перезагрузок ГУ.

---

## Причина проблемы (баг в `valserver`)

В сервисе `com.voyah_invent.valserver` (`iauto.system.val.Service.Impl.ConfigInfoImpl.getConfigInfo`) карта комплектации формируется так:

```java
getConfig(jSONObject, Ecu.ID_CONFIG_POWER_MODE, "BU01", "BU03", "", "");
```

- `ID_CONFIG_POWER_MODE == 0` (EV) → `"BU01": 1`
- `ID_CONFIG_POWER_MODE == 1` (REEV) → `"BU03": 1`
- `ID_CONFIG_POWER_MODE == 2` (**PHEV**) → попадает в пустой ключ `""`, а **`"BU03"` остаётся `0`**

Для сравнения: в штатном `com.voyah.car` (`ECUSettings.getPowerMode`) инженеры VOYAH явно написали `if (intProperty == 2) this.powerType = 1;`, а в `valserver` — забыли. При старте нативный движок `libsceneenginectrl_jni.so` (`SkillCtrl::getAvailableSkillList`) сверяет поле `property` каждого скилла с `valconfigmap`, отфильтровывает все 5 скиллов с `property = "BU03"` и не сохраняет их в локальную БД `sceneengine.db`.

### Почему нельзя просто пропатчить APK

Оба пакета (`com.voyah_invent.scenario` и `com.voyah_invent.valserver`) используют `android:sharedUserId="android.uid.system"` (`uid=1000`) и подписаны официальным платформенным ключом VOYAH (`7f1e0ebc`). Любая модификация APK ломает подпись, и Android отказывается устанавливать такой пакет без обхода проверки подписей в системе.

---

## Как работает решение (технические детали)

Мы не трогаем APK и не инжектим Frida — правим **только локальную SQLite-базу данных приложения**:

```
/data/user/0/com.voyah_invent.scenario/files/sceneengine.db
```

В таблице `skills(id, version, content BLOB)` колонка `content` хранит сериализованный Protobuf `iauto.engine.proto.skill.SkillList` (поле `4: repeated Skill`).

1. **Инъекция 5 недостающих скиллов:** в конец Protobuf BLOB дописываются 5 записей `Skill` (`41988, 42485, 62214, 62215, 62728`) с пустым полем `property` (поле 7 опущено). В формате Protobuf дописывание элементов `repeated`-поля в конец сообщения полностью валидно. При пустом `property` движок `SkillCtrl` не проверяет `valconfigmap`.
2. **Защита от перезаписи при старте (`skills.version = '99.0'`):** при каждом запуске `ScenarioService` метод `DBStorage::Impl::createSkillList()` сравнивает `atoi(builtin_version) < atoi(db_version)`:
   - встроенная версия = `"0.01"` (`atoi == 0`);
   - если в БД тоже `"0.01"`, условие `0 < 0` ложно → движок перезаписывает БД встроенным списком (`[DB] now use built-in skilllist !`);
   - при `skills.version = '99.0'` условие `0 < 99` истинно → движок оставляет локальную БД (`[DB] now use local skilllist !`).

Кодировщик в `patch_sceneengine_db.py` проверен побайтово (`--self-test`) против всех 196 совпадающих скиллов в живой `sceneengine.db`: **0 расхождений**.

---

## Состав репозитория

- `unlock_microscenes.bat` / `rollback_microscenes.bat` — скрипты в один клик для **Windows**.
- `unlock_microscenes.sh` / `rollback_microscenes.sh` — скрипты для **macOS / Linux**.
- `patch_sceneengine_db.py` — автономный Python 3 скрипт (только stdlib, без `protoc`/зависимостей) для инспекции и патчинга `sceneengine.db`.
- `bu03_skills_append.pb` — готовые 2366 байт Protobuf-записей (5 скиллов `BU03` с очищенным `property`), которые можно напрямую дописать в `skills.content`.
- `tools/temp_root_policy.tar.gz` — одноразовая непостоянная политика XDJA IDPS для автоматического получения временного ADB-root на стоковом ГУ (после работы скрипт сам её убирает и возвращает `adbd` в обычный режим).

---

## Продвинутое использование (CLI)

```bash
# Указать конкретный серийник устройства
./unlock_microscenes.sh -s <SERIAL>
unlock_microscenes.bat -s <SERIAL>

# Опционально: дополнительно разблокировать высоту ближнего света (42242, FD01)
# и вкл/выкл главного/пассажирского экранов (45059/45060, SCREENS)
./unlock_microscenes.sh --flags BU03,FD01,SCREENS
unlock_microscenes.bat --flags BU03,FD01,SCREENS

# Просмотр содержимого skills в sceneengine.db
python3 patch_sceneengine_db.py --inspect sceneengine.db

# Патч отдельного файла (по умолчанию --flags BU03 --db-version 99.0)
python3 patch_sceneengine_db.py sceneengine.db -o sceneengine.patched.db

# Проверка побайтовой точности кодировщика против libsceneenginectrl_jni.so
python3 patch_sceneengine_db.py --self-test libsceneenginectrl_jni.so sceneengine.db
```

---

## Интеграция в установщики (например, Passion NG)

После первого запуска `ScenarioService` (когда создан `sceneengine.db`) достаточно выполнить с root-правами (без внешних Protobuf-библиотек):

1. `am force-stop com.voyah_invent.scenario`
2. Открыть `/data/user/0/com.voyah_invent.scenario/files/sceneengine.db`:
   - прочитать `SELECT content FROM skills WHERE id = 1`;
   - проверить, присутствует ли уже skill ID `42485` (например, сканированием тегов `0x22 <varint len> <msg>` и поля 1 varint внутри `Skill`);
   - если нет — дописать байты `bu03_skills_append.pb` в конец `content`;
   - выполнить `UPDATE skills SET version = '99.0', content = ? WHERE id = 1`.
3. Удалить `-wal`/`-shm`/`-journal` (если есть) и восстановить атрибуты файла:
   ```sh
   chown system:system /data/user/0/com.voyah_invent.scenario/files/sceneengine.db
   chmod 600 /data/user/0/com.voyah_invent.scenario/files/sceneengine.db
   chcon u:object_r:system_app_data_file:s0 /data/user/0/com.voyah_invent.scenario/files/sceneengine.db
   ```
4. `am startservice com.voyah_invent.scenario/.service.ScenarioService`

Рекомендуется применять при `Ecu.ID_CONFIG_POWER_MODE == 2` (PHEV), чтобы на чистых EV не появлялись пункты управления ДВС/топливом.

---

## Ограничения

- Проверено на `com.voyah_invent.scenario` v2.0.9 / `com.voyah_invent.valserver` v2.1.0. При обновлении APK рекомендуется прогнать `--self-test`.
- Сброс данных приложения («Очистить данные» в настройках Android) удалит `sceneengine.db` и вернёт заводской набор — достаточно запустить `unlock_microscenes.bat` / `unlock_microscenes.sh` повторно.
- Аналогичным образом можно разблокировать другие флаги (`FD01`, `SA05`, `WN05` и т.д.) через `--flags` и `--skills-json`.

## Лицензия

MIT
