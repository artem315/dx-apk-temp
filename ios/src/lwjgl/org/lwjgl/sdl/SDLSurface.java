package org.lwjgl.sdl;

import java.nio.ByteBuffer;

import static org.lwjgl.system.MemoryUtil.*;

public class SDLSurface {
    protected SDLSurface() {}

    /** Нужна только для значка окна, которого на iOS нет. */
    public static SDL_Surface SDL_CreateSurfaceFrom(int width, int height, int format, ByteBuffer pixels, int pitch) {
        long p = nmemCallocChecked(1, SDL_Surface.SIZEOF);
        memPutInt(p + SDL_Surface.FORMAT, format);
        memPutInt(p + SDL_Surface.W, width);
        memPutInt(p + SDL_Surface.H, height);
        memPutInt(p + SDL_Surface.PITCH, pitch);
        memPutAddress(p + SDL_Surface.PIXELS, memAddressSafe(pixels));
        return SDL_Surface.create(p);
    }

    public static boolean SDL_AddSurfaceAlternateImage(SDL_Surface surface, SDL_Surface image) {
        return true;
    }

    public static void SDL_DestroySurface(SDL_Surface surface) {
        if (surface != null) nmemFree(surface.address());
    }
}
