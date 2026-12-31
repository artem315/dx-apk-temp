package org.lwjgl.sdl;

import org.lwjgl.glfw.GLFW;

public class SDLInit {
    protected SDLInit() {}

    public static boolean SDL_Init(int flags) {
        return GLFW.glfwInit() || DXWindow.fail("GLFW: init failed");
    }

    public static boolean SDL_InitSubSystem(int flags) {
        return SDL_Init(flags);
    }

    public static void SDL_Quit() {
        GLFW.glfwTerminate();
    }

    public static boolean SDL_SetAppMetadataProperty(CharSequence name, CharSequence value) {
        return true;
    }
}
