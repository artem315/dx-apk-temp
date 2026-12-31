package org.lwjgl.sdl;

import org.lwjgl.PointerBuffer;
import org.lwjgl.system.MemoryUtil;

import java.nio.ByteBuffer;
import java.nio.IntBuffer;

public class SDLStdinc {
    protected SDLStdinc() {}

    public static void SDL_free(ByteBuffer memory) {
        MemoryUtil.memFree(memory);
    }

    public static void SDL_free(IntBuffer memory) {
        MemoryUtil.memFree(memory);
    }

    public static void SDL_free(PointerBuffer memory) {
        MemoryUtil.memFree(memory);
    }
}
