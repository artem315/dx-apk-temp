package org.lwjgl.sdl;

public class SDLError {
    protected SDLError() {}

    public static String SDL_GetError() {
        return DXWindow.error;
    }

    public static boolean SDL_ClearError() {
        DXWindow.error = "";
        return true;
    }
}
