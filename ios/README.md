# DX Launcher для iOS

Minecraft: Java Edition на iPhone (основная цель — iPhone 15 Pro Max, минимум iOS 14).

Android-код MojoLauncher на iOS не переносится: там другие окна, загрузка библиотек и правила JIT. Поэтому основа —
[Amethyst-iOS](https://github.com/AngelAuraMC/Amethyst-iOS) (GPLv3), закреплённый коммит указан в `build.sh`. Поверх
него ставятся патчи и ресурсы DX. Собранная `.ipa` распространяется по GPLv3.

## Что даёт основа
Java 8, 17, 21 и 25, JIT на iOS 26 для чипов с TXM (A17 Pro), рендереры GL4ES, ANGLE (Metal), MobileGlues и Zink,
вход Microsoft, Fabric, Forge, модпаки, сенсорное управление, геймпад, 120 Гц.

## Что добавляет DX
- Имя, иконка, свой экран приветствия, id `com.dxlauncher.ios`.
- DX Optimizer: ленивый DataFixerUpper (Minecraft 1.14–1.20.4) и запись FPS в папку `dx` сборки. Выключатель в настройках.
- Java 25 в списке Java по умолчанию (нужна Minecraft 26.1 и новее).
- Автоматическая память 35% вместо 25%, если у приложения есть увеличенный лимит: около 2.8 ГБ на iPhone 15 Pro Max.
- Плащи Cosmetica по умолчанию выключены: они направляют часть запросов игры на сторонний сервер.

## Сборка
Actions → «Сборка iOS» → Run workflow. `.ipa` появится в черновике релиза `ios-test`. Локально на Mac:

    ./gradlew -p ios/agent :dx_optimizer:shadowJar
    ios/build.sh ipa

## Установка на iPhone
1. Поставьте `.ipa` через SideStore или AltStore. С бесплатным Apple ID подпись нужно обновлять раз в 7 дней.
2. Включите режим разработчика: Настройки → Конфиденциальность и безопасность → Режим разработчика.
3. Поставьте StikDebug. Для первой настройки нужен компьютер. Он включает JIT при каждом запуске лаунчера.

## Ограничения
- Minecraft 26.3 и новее не запустится: игре нужен SDL, в основе только GLFW. 26.1 и 26.2 не проверены (им нужен LWJGL 3.4.1, в основе 3.3.3).
- Моды с библиотеками только для ПК или Android не работают.
- Исправлений DX для Android (Mali, Physics Mod, Distant Horizons, Vulkan) здесь нет.
