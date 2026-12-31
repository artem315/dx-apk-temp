package org.lwjgl.sdl;

public class SDLProperties {
    protected SDLProperties() {}

    public static long SDL_GetPointerProperty(int props, CharSequence name, long fallback) {
        return fallback;
    }
}
