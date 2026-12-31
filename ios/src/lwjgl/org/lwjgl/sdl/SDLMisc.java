package org.lwjgl.sdl;

public class SDLMisc {
    protected SDLMisc() {}

    public static boolean SDL_OpenURL(CharSequence url) {
        try {
            // Команду open лаунчер перехватывает и открывает ссылку в iOS.
            Runtime.getRuntime().exec(new String[]{"open", url.toString()});
            return true;
        } catch (java.io.IOException e) {
            return DXWindow.fail(e.toString());
        }
    }
}
