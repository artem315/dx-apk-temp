# DX Launcher для iOS

Minecraft: Java Edition на iPhone (основная цель — iPhone 15 Pro Max, минимум iOS 14).

Android-код MojoLauncher на iOS не переносится: там другие окна, загрузка библиотек и правила JIT. Поэтому основа —
[Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS) (GPLv3), закреплённый коммит указан в `build.sh`. Поверх
него ставятся патчи и ресурсы DX. Собранная `.ipa` распространяется по GPLv3.

## Что даёт основа
Java 8, 17, 21 и 25, JIT на iOS 26 для чипов с TXM (A17 Pro), рендереры GL4ES, ANGLE (Metal), MobileGlues и Zink,
вход Microsoft, Fabric, Forge, модпаки, сенсорное управление, геймпад, 120 Гц.

## Что добавляет DX
Интерфейс Android-версии 3.13 написан для iOS заново (`src/dx`, Objective-C) и заменяет оболочку Amethyst. Тексты, значки и
шрифт берутся из Android-ресурсов: `python3 ios/tools/make_resources.py`.

- **Главный экран и сборки.** Своя папка, значок, рендерер, Java, аргументы и управление у каждой сборки.
- **Версии и загрузчики.** Vanilla, Fabric, Quilt; Forge и NeoForge ставит их официальный установщик.
- **Performance.** Профили SAFE, BALANCED, EXTREME (флаги JVM), память -Xmx и -Xms, итоговые аргументы, последний запуск.
- **JAR Optimizer.** Патчи агента `dx_optimizer`, проверка SHA-256 клиента, возврат к исходной игре, журнал шейдеров.
- **Benchmark, DX Core, Java.** Замеры FPS и сравнение, ограничение FPS, время запуска, журнал, список Java.
- **Рендереры.** Советы для выбранной версии игры.
- **Менеджер модов.** Modrinth и CurseForge (ключ пользователя), обновления, резервные копии, поиск нативного кода.
- **Модпаки** `.mrpack` и CurseForge, **шейдеры** с пресетом для Complementary, **загрузчик сборок** с SHA-256 и Ed25519.

Настройки сборки применяются при запуске (`DXLaunch*` в `DXGame.m`, вызовы из `JavaLauncher.m`). Плащи Cosmetica выключены:
они направляют часть запросов игры на сторонний сервер.

## Сборка
Actions → «Сборка iOS» → Run workflow. `.ipa` появится в черновике релиза `ios-test`, снимки всех экранов — в артефакте
`ios-check`. Режим `check` за пару минут проверяет только синтаксис кода DX. Локально на Mac:

    ./gradlew -p ios/agent :dx_optimizer:shadowJar
    ios/build.sh ipa

## Установка на iPhone
1. Поставьте `.ipa` через SideStore или AltStore. С бесплатным Apple ID подпись нужно обновлять раз в 7 дней.
2. Включите режим разработчика: Настройки → Конфиденциальность и безопасность → Режим разработчика.
3. Поставьте StikDebug. Для первой настройки нужен компьютер. Он включает JIT при каждом запуске лаунчера.

JIT работает, только если у приложения есть право `get-task-allow = true`. В `.ipa` оно включено, но при установке
приложение подписывается заново. SideStore и AltStore используют сертификат разработчика и сохраняют это право. Подпись
корпоративным сертификатом (Scarlet и похожие магазины) или купленным distribution-сертификатом его убирает: StikDebug
покажет «No JIT Apps Found», а лаунчер предупредит об этом на главном экране.

Свой сертификат в Scarlet, ESign или Feather подходит, если он типа Development и выпущен на UDID этого iPhone. App ID
лучше явный, `com.dxlauncher.ios`, с возможностями Increased Memory Limit и Extended Virtual Addressing: профиль с
`*` их не даёт, и памяти для игры будет меньше.

## Ограничения
- Minecraft 26.1–26.4 идёт через MobileGlues 2 (OpenGL). Вызовы SDL из 26.3+ переведены на GLFW лаунчера (`src/lwjgl`).
  Проверено на Linux поверх ANGLE с OpenGL ES 3.0, на iPhone ещё нет. Встроенный Vulkan выключен. 26.5 и новее закрыты.
- MobileGlues 2 распространяется по LGPL-2.1, изменения лежат в `patches/mobileglues2`. JNA — по LGPL-2.1 или Apache-2.0.
- Моды с библиотеками только для ПК или Android не работают.
- Исправлений DX для Android (Mali, Physics Mod, Distant Horizons, Vulkan) здесь нет: это библиотеки под Android.
- Плагины-рендереры, настройки ANGLE и привязка к большим ядрам — только на Android.
