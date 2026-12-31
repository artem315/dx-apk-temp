package org.lwjgl.sdl;

import java.nio.IntBuffer;

public class SDLMessageBox {
    protected SDLMessageBox() {}

    /** Окно показать нельзя: текст идёт в журнал, выбирается первая кнопка (у Minecraft это «продолжить»). */
    public static boolean SDL_ShowMessageBox(SDL_MessageBoxData data, IntBuffer button) {
        System.err.println("[DX SDL] " + data.titleString() + ": " + data.messageString());
        SDL_MessageBoxButtonData.Buffer buttons = data.buttons();
        if (button != null) button.put(button.position(), buttons == null || !buttons.hasRemaining() ? -1 : buttons.get(0).buttonID());
        return true;
    }

    public static boolean SDL_ShowSimpleMessageBox(int flags, CharSequence title, CharSequence message, long window) {
        System.err.println("[DX SDL] " + title + ": " + message);
        return true;
    }
}
