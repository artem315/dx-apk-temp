package org.lwjgl.sdl;

import org.lwjgl.system.SharedLibrary;

public final class SDL {
    private SDL() {}

    /** Самой SDL нет: её заменяет GLFW лаунчера, см. DXWindow. */
    public static SharedLibrary getLibrary() {
        return org.lwjgl.glfw.GLFW.getLibrary();
    }
}
