package org.lwjgl.sdl;

import org.lwjgl.glfw.GLFW;
import org.lwjgl.system.MemoryUtil;

import java.nio.ByteBuffer;

public class SDLClipboard {
    protected SDLClipboard() {}

    public static String SDL_GetClipboardText() {
        String s = DXWindow.context == 0 ? null : GLFW.glfwGetClipboardString(DXWindow.context);
        return s == null ? "" : s;
    }

    public static boolean SDL_HasClipboardText() {
        return !SDL_GetClipboardText().isEmpty();
    }

    public static boolean SDL_SetClipboardText(ByteBuffer text) {
        return SDL_SetClipboardText(MemoryUtil.memUTF8(MemoryUtil.memAddress(text)));
    }

    public static boolean SDL_SetClipboardText(CharSequence text) {
        if (DXWindow.context == 0) return DXWindow.fail("No window");
        // GLFW лаунчера копирует буфер целиком, поэтому строка передаётся без завершающего нуля.
        ByteBuffer utf8 = MemoryUtil.memUTF8(text, true);
        try {
            if (System.getenv("BUNDLE_PATH") != null) utf8.limit(utf8.limit() - 1);
            GLFW.glfwSetClipboardString(DXWindow.context, utf8);
        } finally {
            MemoryUtil.memFree(utf8);
        }
        return true;
    }
}
