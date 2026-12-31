package org.lwjgl.sdl;

import org.lwjgl.PointerBuffer;
import org.lwjgl.glfw.GLFW;
import org.lwjgl.glfw.GLFWVidMode;
import org.lwjgl.system.JNI;
import org.lwjgl.system.MemoryStack;

import java.nio.ByteBuffer;
import java.nio.IntBuffer;

import static org.lwjgl.system.MemoryUtil.*;

public class SDLVideo {
    private static final int DISPLAY = 1;
    private static final long FULLSCREEN = 0x1, INPUT_FOCUS = 0x200, MOUSE_FOCUS = 0x400;
    private static SDL_DisplayMode mode;
    private static long current;

    protected SDLVideo() {}

    public static String SDL_GetCurrentVideoDriver() {
        return "dx-glfw";
    }

    // Экран

    public static IntBuffer SDL_GetDisplays() {
        IntBuffer ids = memAllocInt(1);
        ids.put(0, DISPLAY);
        return ids;
    }

    public static int SDL_GetPrimaryDisplay() {
        return DISPLAY;
    }

    public static int SDL_GetDisplayForWindow(long window) {
        return DISPLAY;
    }

    public static String SDL_GetDisplayName(int display) {
        return "Screen";
    }

    private static SDL_DisplayMode mode() {
        if (mode == null) mode = SDL_DisplayMode.create(nmemCallocChecked(1, SDL_DisplayMode.SIZEOF));
        GLFWVidMode real = GLFW.glfwGetVideoMode(GLFW.glfwGetPrimaryMonitor());
        fill(mode.address(), real);
        return mode;
    }

    private static void fill(long p, GLFWVidMode real) {
        memPutInt(p + SDL_DisplayMode.DISPLAYID, DISPLAY);
        memPutInt(p + SDL_DisplayMode.FORMAT, SDLPixels.XRGB8888);
        memPutInt(p + SDL_DisplayMode.W, real.width());
        memPutInt(p + SDL_DisplayMode.H, real.height());
        memPutFloat(p + SDL_DisplayMode.PIXEL_DENSITY, 1);
        memPutFloat(p + SDL_DisplayMode.REFRESH_RATE, real.refreshRate());
        memPutInt(p + SDL_DisplayMode.REFRESH_RATE_NUMERATOR, real.refreshRate());
        memPutInt(p + SDL_DisplayMode.REFRESH_RATE_DENOMINATOR, 1);
    }

    public static SDL_DisplayMode SDL_GetCurrentDisplayMode(int display) {
        return mode();
    }

    public static SDL_DisplayMode SDL_GetDesktopDisplayMode(int display) {
        return mode();
    }

    public static PointerBuffer SDL_GetFullscreenDisplayModes(int display) {
        PointerBuffer modes = memAllocPointer(1);
        modes.put(0, mode().address());
        return modes;
    }

    public static boolean SDL_GetClosestFullscreenDisplayMode(int display, int w, int h, float rate, boolean dense, SDL_DisplayMode out) {
        memCopy(mode().address(), out.address(), SDL_DisplayMode.SIZEOF);
        return true;
    }

    public static boolean SDL_GetDisplayBounds(int display, SDL_Rect rect) {
        long p = rect.address();
        memPutInt(p + SDL_Rect.X, 0);
        memPutInt(p + SDL_Rect.Y, 0);
        memPutInt(p + SDL_Rect.W, mode().w());
        memPutInt(p + SDL_Rect.H, mode().h());
        return true;
    }

    // Окно

    public static long SDL_CreateWindow(CharSequence title, int w, int h, long flags) {
        return DXWindow.create(title, flags);
    }

    public static void SDL_DestroyWindow(long window) {
        DXWindow.windows.remove(window);
    }

    public static long SDL_GetWindowFlags(long window) {
        DXWindow.Window w = DXWindow.windows.get(window);
        return w == null ? 0 : w.flags & ~0x8L | INPUT_FOCUS | MOUSE_FOCUS;
    }

    public static int SDL_GetWindowProperties(long window) {
        return 0;
    }

    public static float SDL_GetWindowPixelDensity(long window) {
        return 1;
    }

    private static void put(IntBuffer a, int x, IntBuffer b, int y) {
        if (a != null) a.put(a.position(), x);
        if (b != null) b.put(b.position(), y);
    }

    public static boolean SDL_GetWindowPosition(long window, IntBuffer x, IntBuffer y) {
        put(x, 0, y, 0);
        return true;
    }

    public static boolean SDL_GetWindowSize(long window, IntBuffer w, IntBuffer h) {
        return SDL_GetWindowSizeInPixels(window, w, h);
    }

    public static boolean SDL_GetWindowSizeInPixels(long window, IntBuffer w, IntBuffer h) {
        int[] size = DXWindow.size();
        put(w, size[0], h, size[1]);
        return true;
    }

    public static SDL_DisplayMode SDL_GetWindowFullscreenMode(long window) {
        return null;
    }

    public static boolean SDL_SetWindowFullscreenMode(long window, SDL_DisplayMode mode) {
        return true;
    }

    public static boolean SDL_SetWindowFullscreen(long window, boolean on) {
        DXWindow.resend();
        DXWindow.Window w = DXWindow.windows.get(window);
        if (w == null) return DXWindow.fail("Invalid window");
        w.flags = on ? w.flags | FULLSCREEN : w.flags & ~FULLSCREEN;
        return true;
    }

    public static boolean SDL_SetWindowTitle(long window, CharSequence title) {
        DXWindow.Window w = DXWindow.windows.get(window);
        if (w == null) return DXWindow.fail("Invalid window");
        w.title = title.toString();
        if (DXWindow.context != 0) GLFW.glfwSetWindowTitle(DXWindow.context, title);
        return true;
    }

    public static boolean SDL_SetWindowBordered(long window, boolean on) {
        return true;
    }

    public static boolean SDL_SetWindowIcon(long window, SDL_Surface icon) {
        return true;
    }

    public static boolean SDL_SetWindowMaximumSize(long window, int w, int h) {
        return true;
    }

    public static boolean SDL_SetWindowMinimumSize(long window, int w, int h) {
        return true;
    }

    public static boolean SDL_SetWindowMouseGrab(long window, boolean on) {
        return true;
    }

    public static boolean SDL_SetWindowPosition(long window, int x, int y) {
        return true;
    }

    /** Размер окна задаёт экран iPhone. */
    public static boolean SDL_SetWindowSize(long window, int w, int h) {
        DXWindow.resend();
        return true;
    }

    public static boolean SDL_RestoreWindow(long window) {
        return true;
    }

    public static boolean SDL_ShowWindow(long window) {
        DXWindow.activate();
        if (DXWindow.context != 0) GLFW.glfwShowWindow(DXWindow.context);
        return true;
    }

    public static boolean SDL_SyncWindow(long window) {
        return true;
    }

    // OpenGL

    public static boolean SDL_GL_LoadLibrary(ByteBuffer path) {
        try {
            GLFW.glfwDefaultWindowHints();
            GLFW.glfwWindowHint(GLFW.GLFW_CONTEXT_VERSION_MAJOR, 3);
            System.out.println("[DX SDL] OpenGL: " + DXWindow.gl().getPath());
            return true;
        } catch (Throwable e) {
            return DXWindow.fail(e.toString());
        }
    }

    public static boolean SDL_GL_LoadLibrary(CharSequence path) {
        return SDL_GL_LoadLibrary((ByteBuffer) null);
    }

    public static void SDL_GL_UnloadLibrary() {}

    public static long SDL_GL_GetProcAddress(ByteBuffer name) {
        return DXWindow.procAddress(name);
    }

    public static long SDL_GL_GetProcAddress(CharSequence name) {
        try (MemoryStack stack = MemoryStack.stackPush()) {
            return DXWindow.procAddress(stack.ASCII(name));
        }
    }

    public static boolean SDL_GL_SetAttribute(int attribute, int value) {
        DXWindow.attributes.put(attribute, value);
        return true;
    }

    /** Версию (17 и 18) сообщает сам драйвер, остальное возвращается как запрошено. */
    public static boolean SDL_GL_GetAttribute(int attribute, IntBuffer value) {
        if (attribute != 17 && attribute != 18) {
            value.put(value.position(), DXWindow.attributes.getOrDefault(attribute, 0));
            return true;
        }
        if (current == 0) return DXWindow.fail("No OpenGL context");
        JNI.callPV(attribute == 17 ? 0x821B : 0x821C, memAddress(value), SDL_GL_GetProcAddress("glGetIntegerv"));
        return true;
    }

    public static long SDL_GL_CreateContext(long window) {
        return SDL_GL_MakeCurrentNew(DXWindow.createContext());
    }

    // SDL делает новый контекст текущим.
    private static long SDL_GL_MakeCurrentNew(long context) {
        if (context != 0) SDL_GL_MakeCurrent(0, context);
        return context;
    }

    public static boolean SDL_GL_DestroyContext(long context) {
        if (current == context) SDL_GL_MakeCurrent(0, 0);
        DXWindow.destroyContext(context);
        return true;
    }

    public static boolean SDL_GL_MakeCurrent(long window, long context) {
        GLFW.glfwMakeContextCurrent(context);
        current = context;
        return true;
    }

    public static long SDL_GL_GetCurrentContext() {
        return current;
    }

    public static boolean SDL_GL_SetSwapInterval(int interval) {
        GLFW.glfwSwapInterval(interval);
        return true;
    }

    public static boolean SDL_GL_SwapWindow(long window) {
        GLFW.glfwSwapBuffers(DXWindow.context);
        return true;
    }
}
