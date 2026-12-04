# voyah-microscenes-unlock

Разблокировка скрытых PHEV-действий и условий в штатном приложении микросцен **VOYAH H53 (Passion)** (`com.voyah_invent.scenario`) — **без Frida, без модификации APK и без нарушения платформенной подписи VOYAH**.

## Что разблокируется (флаг `BU03`)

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

## Как работает решение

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

- `patch_sceneengine_db.py` — автономный Python 3 скрипт (только stdlib, без `protoc`/зависимостей) для инспекции и патчинга `sceneengine.db`.
- `bu03_skills_append.pb` — готовые 2366 байт Protobuf-записей (5 скиллов `BU03` с очищенным `property`), которые можно напрямую дописать в `skills.content`.
- `unlock_microscenes.sh` — автоматический скрипт: бэкап → патч → загрузка с сохранением `chown`/`chmod`/`chcon` → перезапуск `ScenarioService` → проверка по `logcat`.
- `rollback_microscenes.sh` — откат к сохранённому бэкапу.

---

## Быстрый старт (ADB + root)

Требования: подключённое по USB ГУ с root-доступом (`adb root` либо `su 0,shell`), `adb` и `python3` на компьютере.

```bash
# 1. Разблокировать 5 PHEV-скиллов (создаст бэкап в ./backups/)
./unlock_microscenes.sh
# или с указанием серийника:
./unlock_microscenes.sh -s <SERIAL>

# 2. Откат при необходимости
./rollback_microscenes.sh
```

Ручная работа с файлом БД:

```bash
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
- Сброс данных приложения («Очистить данные» в настройках Android) удалит `sceneengine.db` и вернёт заводской набор — достаточно запустить `unlock_microscenes.sh` повторно.
- Аналогичным образом можно разблокировать другие флаги (`FD01`, `SA05`, `WN05` и т.д.) через `--flags` и `--skills-json`.

## Лицензия

MIT
