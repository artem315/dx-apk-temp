package org.lwjgl.sdl;

import static org.lwjgl.system.MemoryUtil.*;

public class SDLPixels {
    static final int XRGB8888 = 0x16161804;
    private static SDL_PixelFormatDetails details;

    protected SDLPixels() {}

    public static SDL_PixelFormatDetails SDL_GetPixelFormatDetails(int format) {
        if (format != XRGB8888) return null;
        if (details == null) {
            long p = nmemCallocChecked(1, SDL_PixelFormatDetails.SIZEOF);
            memPutInt(p + SDL_PixelFormatDetails.FORMAT, format);
            memPutByte(p + SDL_PixelFormatDetails.BITS_PER_PIXEL, (byte) 24);
            memPutByte(p + SDL_PixelFormatDetails.BYTES_PER_PIXEL, (byte) 4);
            memPutByte(p + SDL_PixelFormatDetails.RBITS, (byte) 8);
            memPutByte(p + SDL_PixelFormatDetails.GBITS, (byte) 8);
            memPutByte(p + SDL_PixelFormatDetails.BBITS, (byte) 8);
            details = SDL_PixelFormatDetails.create(p);
        }
        return details;
    }
}
