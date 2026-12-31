package org.lwjgl.sdl;

import java.nio.FloatBuffer;

public class SDLMouse {
    protected SDLMouse() {}

    public static int SDL_GetMouseState(FloatBuffer x, FloatBuffer y) {
        if (x != null) x.put(x.position(), DXWindow.mouseX);
        if (y != null) y.put(y.position(), DXWindow.mouseY);
        return DXWindow.buttons;
    }

    /** Окно занимает весь экран и стоит в точке 0,0. */
    public static int SDL_GetGlobalMouseState(FloatBuffer x, FloatBuffer y) {
        return SDL_GetMouseState(x, y);
    }

    public static boolean SDL_SetWindowRelativeMouseMode(long window, boolean enabled) {
        DXWindow.setRelative(enabled);
        return true;
    }

    public static boolean SDL_GetWindowRelativeMouseMode(long window) {
        return DXWindow.relative;
    }

    public static void SDL_WarpMouseInWindow(long window, float x, float y) {
        DXWindow.warp(x, y);
    }

    public static long SDL_CreateSystemCursor(int id) {
        return id + 1;
    }

    public static long SDL_GetDefaultCursor() {
        return 1;
    }

    public static boolean SDL_SetCursor(long cursor) {
        return true;
    }

    public static void SDL_DestroyCursor(long cursor) {}

    public static boolean SDL_ShowCursor() {
        return true;
    }

    public static boolean SDL_HideCursor() {
        return true;
    }
}
