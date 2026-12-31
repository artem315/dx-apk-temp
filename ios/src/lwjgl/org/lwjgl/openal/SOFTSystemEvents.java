package org.lwjgl.openal;

/** DX Launcher: событий смены звукового устройства нет, Minecraft 26.1+ проверяет устройства сам по таймеру. */
public class SOFTSystemEvents {
    public static final int ALC_EVENT_SUPPORTED_SOFT = 0x19D9, ALC_EVENT_NOT_SUPPORTED_SOFT = 0x19DA;

    protected SOFTSystemEvents() {}

    public static int alcEventIsSupportedSOFT(int eventType, int deviceType) {
        return ALC_EVENT_NOT_SUPPORTED_SOFT;
    }

    public static boolean alcEventControlSOFT(int[] events, boolean enable) {
        return false;
    }

    public static void alcEventCallbackSOFT(SOFTSystemEventProcI callback, long userParam) {}
}
