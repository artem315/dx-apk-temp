package org.lwjgl.sdl;

public class SDLPlatform {
    protected SDLPlatform() {}

    public static String SDL_GetPlatform() {
        return "iOS";
    }
}
