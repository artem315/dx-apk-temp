package org.lwjgl.sdl;

public class SDLTimer {
    private static final long START = System.nanoTime();

    protected SDLTimer() {}

    public static long SDL_GetTicksNS() {
        return System.nanoTime() - START;
    }

    public static long SDL_GetTicks() {
        return SDL_GetTicksNS() / 1000000;
    }
}
