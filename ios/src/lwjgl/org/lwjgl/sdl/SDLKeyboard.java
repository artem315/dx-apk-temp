package org.lwjgl.sdl;

import java.nio.ByteBuffer;

public class SDLKeyboard {
    protected SDLKeyboard() {}

    public static ByteBuffer SDL_GetKeyboardState() {
        return DXWindow.keyboard;
    }

    public static short SDL_GetModState() {
        return (short) DXWindow.mods();
    }

    public static int SDL_GetKeyFromScancode(int scancode, short mod, boolean event) {
        return DXKeys.keycode(scancode);
    }

    public static String SDL_GetKeyName(int key) {
        return DXKeys.name(key);
    }

    public static boolean SDL_StartTextInput(long window) {
        return DXWindow.textInput = true;
    }

    public static boolean SDL_StopTextInput(long window) {
        DXWindow.textInput = false;
        return true;
    }

    public static boolean SDL_TextInputActive(long window) {
        return DXWindow.textInput;
    }

    public static boolean SDL_ClearComposition(long window) {
        return true;
    }

    public static boolean SDL_SetTextInputArea(long window, SDL_Rect.Buffer rect, int cursor) {
        return true;
    }
}
