package org.lwjgl.glfw;

/** Подделка LWJGL для теста счётчика кадров. */
public final class GLFW {
    public static int swaps;

    public static void glfwSwapBuffers(long window) {
        swaps++;
    }
}
