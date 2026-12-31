package org.lwjgl.sdl;

import org.lwjgl.glfw.*;
import org.lwjgl.opengl.GL;
import org.lwjgl.system.*;

import java.nio.*;
import java.util.*;

import static org.lwjgl.glfw.GLFW.*;
import static org.lwjgl.system.MemoryUtil.*;

/**
 * DX Launcher: Minecraft 26.3+ создаёт окно и читает ввод через SDL3, которого нет для iOS.
 * Классы SDL* этого пакета написаны для лаунчера и переводят вызовы в его GLFW. Самой SDL здесь нет,
 * структуры SDL_* взяты из официального lwjgl-sdl.
 *
 * Настоящее окно одно и появляется вместе с контекстом OpenGL, окна SDL хранятся как записи.
 */
final class DXWindow {
    static final int
        QUIT = 0x100, RESIZED = 0x206, PIXEL_SIZE = 0x207, FOCUS_GAINED = 0x20E, FOCUS_LOST = 0x20F, CLOSE = 0x210,
        KEY_DOWN = 0x300, KEY_UP = 0x301, TEXT_INPUT = 0x303,
        MOUSE_MOTION = 0x400, BUTTON_DOWN = 0x401, BUTTON_UP = 0x402, WHEEL = 0x403,
        DROP_FILE = 0x1000, DROP_BEGIN = 0x1002, DROP_COMPLETE = 0x1003;

    static final class Window {
        long flags;
        String title = "";
    }

    static final class Event {
        int type, a, b, mod;
        boolean repeat;
        float x, y, dx, dy;
        String text;
    }

    static final Map<Long, Window> windows = new LinkedHashMap<>();
    static final ArrayDeque<Event> events = new ArrayDeque<>();
    static final Map<Integer, Integer> attributes = new HashMap<>();
    static final ByteBuffer keyboard = memCalloc(512);
    static String error = "";
    static long context;
    static boolean relative, textInput;
    static float mouseX, mouseY;
    static int buttons, lockMods;

    private static long nextWindow = 1;
    private static boolean firstMove = true;
    private static final Object[] callbacks = new Object[9];

    private DXWindow() {}

    static boolean fail(String message) {
        error = message;
        return false;
    }

    static long create(CharSequence title, long flags) {
        Window w = new Window();
        w.flags = flags;
        w.title = String.valueOf(title);
        long handle = nextWindow++;
        windows.put(handle, w);
        return handle;
    }

    /** Окно, которому принадлежат события: последнее созданное. */
    static long active() {
        long last = 0;
        for (long h : windows.keySet()) last = h;
        return last;
    }

    static int[] size() {
        int[] w = new int[1], h = new int[1];
        if (context != 0) glfwGetFramebufferSize(context, w, h);
        if (w[0] <= 0 || h[0] <= 0) {
            GLFWVidMode mode = glfwGetVideoMode(glfwGetPrimaryMonitor());
            if (mode != null) return new int[]{mode.width(), mode.height()};
        }
        return new int[]{w[0], h[0]};
    }

    static long createContext() {
        glfwDefaultWindowHints();
        glfwWindowHint(GLFW_CONTEXT_VERSION_MAJOR, attributes.getOrDefault(17, 3));
        glfwWindowHint(GLFW_CONTEXT_VERSION_MINOR, attributes.getOrDefault(18, 3));
        glfwWindowHint(GLFW_OPENGL_PROFILE, GLFW_OPENGL_CORE_PROFILE);
        glfwWindowHint(GLFW_OPENGL_FORWARD_COMPAT, GLFW_TRUE);
        int[] size = size();
        long handle = glfwCreateWindow(size[0], size[1], "Minecraft", 0, context);
        if (handle == 0) {
            error = "GLFW: OpenGL context was not created";
            return 0;
        }
        if (context == 0) {
            context = handle;
            listen(handle);
            glfwShowWindow(handle);
        }
        return handle;
    }

    static void destroyContext(long handle) {
        if (handle == 0) return;
        if (handle == context) context = 0;
        glfwDestroyWindow(handle);
    }

    static void setRelative(boolean on) {
        relative = on;
        if (context == 0) return;
        glfwSetInputMode(context, GLFW_CURSOR, on ? GLFW_CURSOR_DISABLED : GLFW_CURSOR_NORMAL);
        readCursor();
    }

    static void warp(float x, float y) {
        if (context == 0) return;
        glfwSetCursorPos(context, x, y);
        mouseX = x;
        mouseY = y;
    }

    private static void readCursor() {
        double[] x = new double[1], y = new double[1];
        glfwGetCursorPos(context, x, y);
        mouseX = (float) x[0];
        mouseY = (float) y[0];
    }

    /** Игра принимает мышь только у активного окна. На iPhone окно одно и активно всегда, само событие не приходит. */
    static void activate() {
        post(FOCUS_GAINED, 0, 0);
        resend();
    }

    /** Размер задаёт экран, а не игра: без этого события она считает окно маленьким и касания попадают мимо кнопок. */
    static void resend() {
        int[] size = size();
        onSize(size[0], size[1]);
    }

    // -Ddx.sdl.debug=true пишет события в журнал.
    private static final boolean DEBUG = Boolean.getBoolean("dx.sdl.debug");

    private static void post(Event e) {
        if (DEBUG) System.err.println("[DX SDL] 0x" + Integer.toHexString(e.type) + " " + e.a + " " + e.b + " " + e.x + " " + e.y + " " + e.dx + " " + e.dy + " " + e.text);
        events.add(e);
    }

    private static void post(int type, int a, int b) {
        Event e = new Event();
        e.type = type;
        e.a = a;
        e.b = b;
        post(e);
    }

    // Ссылки на обработчики хранятся, иначе сборщик мусора освободит их вместе с машинным кодом.
    private static void listen(long handle) {
        GLFWKeyCallback key = GLFWKeyCallback.create((w, code, scancode, action, mods) -> onKey(code, action, mods));
        GLFWCharCallback chr = GLFWCharCallback.create((w, codepoint) -> onChar(codepoint));
        GLFWCursorPosCallback pos = GLFWCursorPosCallback.create((w, x, y) -> onMove((float) x, (float) y));
        GLFWMouseButtonCallback button = GLFWMouseButtonCallback.create((w, b, action, mods) -> onButton(b, action));
        GLFWScrollCallback scroll = GLFWScrollCallback.create((w, x, y) -> onScroll((float) x, (float) y));
        GLFWFramebufferSizeCallback size = GLFWFramebufferSizeCallback.create((w, x, y) -> onSize(x, y));
        GLFWWindowFocusCallback focus = GLFWWindowFocusCallback.create((w, on) -> post(on ? FOCUS_GAINED : FOCUS_LOST, 0, 0));
        GLFWWindowCloseCallback close = GLFWWindowCloseCallback.create(w -> post(CLOSE, 0, 0));
        GLFWDropCallback drop = GLFWDropCallback.create((w, count, names) -> onDrop(count, names));
        Object[] all = {key, chr, pos, button, scroll, size, focus, close, drop};
        System.arraycopy(all, 0, callbacks, 0, all.length);
        glfwSetKeyCallback(handle, key);
        glfwSetCharCallback(handle, chr);
        glfwSetCursorPosCallback(handle, pos);
        glfwSetMouseButtonCallback(handle, button);
        glfwSetScrollCallback(handle, scroll);
        glfwSetFramebufferSizeCallback(handle, size);
        glfwSetWindowFocusCallback(handle, focus);
        glfwSetWindowCloseCallback(handle, close);
        glfwSetDropCallback(handle, drop);
    }

    private static void onKey(int code, int action, int mods) {
        int scancode = DXKeys.scancode(code);
        if (scancode == 0) return;
        lockMods = ((mods & GLFW_MOD_CAPS_LOCK) != 0 ? 0x2000 : 0) | ((mods & GLFW_MOD_NUM_LOCK) != 0 ? 0x1000 : 0);
        keyboard.put(scancode, (byte) (action == GLFW_RELEASE ? 0 : 1));
        Event e = new Event();
        e.type = action == GLFW_RELEASE ? KEY_UP : KEY_DOWN;
        e.a = scancode;
        e.mod = mods();
        e.b = DXKeys.keycode(scancode);
        e.repeat = action == GLFW_REPEAT;
        post(e);
    }

    static int mods() {
        int m = lockMods;
        int[] codes = {225, 1, 229, 2, 224, 0x40, 228, 0x80, 226, 0x100, 230, 0x200, 227, 0x400, 231, 0x800};
        for (int i = 0; i < codes.length; i += 2) if (keyboard.get(codes[i]) != 0) m |= codes[i + 1];
        return m;
    }

    /** SDL присылает текст, только пока игра открыла поле ввода. */
    private static void onChar(int codepoint) {
        if (!textInput || codepoint < 32 || codepoint == 127) return;
        Event e = new Event();
        e.type = TEXT_INPUT;
        e.text = new String(Character.toChars(codepoint));
        post(e);
    }

    private static void onMove(float x, float y) {
        Event e = new Event();
        e.type = MOUSE_MOTION;
        e.x = x;
        e.y = y;
        if (!firstMove) {
            e.dx = x - mouseX;
            e.dy = y - mouseY;
        }
        firstMove = false;
        mouseX = x;
        mouseY = y;
        post(e);
    }

    private static void onButton(int button, int action) {
        // GLFW: 0 левая, 1 правая, 2 средняя. SDL: 1 левая, 2 средняя, 3 правая.
        int sdl = button == 1 ? 3 : button == 2 ? 2 : button + 1;
        if (action == GLFW_RELEASE) buttons &= ~(1 << (sdl - 1));
        else buttons |= 1 << (sdl - 1);
        post(action == GLFW_RELEASE ? BUTTON_UP : BUTTON_DOWN, sdl, 0);
    }

    private static void onScroll(float x, float y) {
        Event e = new Event();
        e.type = WHEEL;
        e.x = x;
        e.y = y;
        post(e);
    }

    private static void onSize(int w, int h) {
        if (w <= 0 || h <= 0) return;
        post(RESIZED, w, h);
        post(PIXEL_SIZE, w, h);
    }

    private static void onDrop(int count, long names) {
        post(DROP_BEGIN, 0, 0);
        for (int i = 0; i < count; i++) {
            Event e = new Event();
            e.type = DROP_FILE;
            e.text = GLFWDropCallback.getName(names, i);
            post(e);
        }
        post(DROP_COMPLETE, 0, 0);
    }

    static void pump() {
        if (context != 0) glfwPollEvents();
    }

    // Строка события живёт до следующего события, как и у SDL (там до следующей прокачки очереди).
    private static ByteBuffer text;

    static boolean poll(SDL_Event out) {
        if (events.isEmpty()) pump();
        Event e = events.poll();
        if (e == null) return false;
        long p = out.address();
        memSet(p, 0, SDL_Event.SIZEOF);
        memPutInt(p, e.type);
        memPutLong(p + SDL_KeyboardEvent.TIMESTAMP, System.nanoTime());
        memPutInt(p + SDL_KeyboardEvent.WINDOWID, (int) active());
        if (e.text != null) {
            if (text != null) memFree(text);
            text = memUTF8(e.text);
        }
        switch (e.type) {
            case KEY_DOWN:
            case KEY_UP:
                memPutInt(p + SDL_KeyboardEvent.SCANCODE, e.a);
                memPutInt(p + SDL_KeyboardEvent.KEY, e.b);
                memPutShort(p + SDL_KeyboardEvent.MOD, (short) e.mod);
                memPutByte(p + SDL_KeyboardEvent.DOWN, (byte) (e.type == KEY_DOWN ? 1 : 0));
                memPutByte(p + SDL_KeyboardEvent.REPEAT, (byte) (e.repeat ? 1 : 0));
                break;
            case TEXT_INPUT:
                memPutAddress(p + SDL_TextInputEvent.TEXT, memAddress(text));
                break;
            case MOUSE_MOTION:
                memPutInt(p + SDL_MouseMotionEvent.STATE, buttons);
                memPutFloat(p + SDL_MouseMotionEvent.X, e.x);
                memPutFloat(p + SDL_MouseMotionEvent.Y, e.y);
                memPutFloat(p + SDL_MouseMotionEvent.XREL, e.dx);
                memPutFloat(p + SDL_MouseMotionEvent.YREL, e.dy);
                break;
            case BUTTON_DOWN:
            case BUTTON_UP:
                memPutByte(p + SDL_MouseButtonEvent.BUTTON, (byte) e.a);
                memPutByte(p + SDL_MouseButtonEvent.DOWN, (byte) (e.type == BUTTON_DOWN ? 1 : 0));
                memPutByte(p + SDL_MouseButtonEvent.CLICKS, (byte) 1);
                memPutFloat(p + SDL_MouseButtonEvent.X, mouseX);
                memPutFloat(p + SDL_MouseButtonEvent.Y, mouseY);
                break;
            case WHEEL:
                memPutFloat(p + SDL_MouseWheelEvent.X, e.x);
                memPutFloat(p + SDL_MouseWheelEvent.Y, e.y);
                memPutFloat(p + SDL_MouseWheelEvent.MOUSE_X, mouseX);
                memPutFloat(p + SDL_MouseWheelEvent.MOUSE_Y, mouseY);
                break;
            case DROP_FILE:
                memPutAddress(p + SDL_DropEvent.DATA, memAddress(text));
                break;
            case RESIZED:
            case PIXEL_SIZE:
                memPutInt(p + SDL_WindowEvent.DATA1, e.a);
                memPutInt(p + SDL_WindowEvent.DATA2, e.b);
                break;
            default:
        }
        return true;
    }

    /** Библиотека рендерера: имя выбирает лаунчер, при «авто» оно меняется после подсказки версии контекста. */
    private static SharedLibrary gl;
    private static String glName;

    static SharedLibrary gl() {
        String name = System.getProperty("org.lwjgl.opengl.libname");
        if (gl == null || !Objects.equals(name, glName)) {
            gl = name == null
                ? Library.loadNative(GL.class, "org.lwjgl.opengl", Configuration.OPENGL_LIBRARY_NAME, "libGL.so.1", "libGL.so")
                : Library.loadNative(GL.class, "org.lwjgl.opengl", name, false);
            glName = name;
        }
        return gl;
    }

    static long procAddress(ByteBuffer name) {
        long p = gl().getFunctionAddress(name);
        if (p != 0) return p;
        long ext = gl().getFunctionAddress("glXGetProcAddress");
        return ext == 0 ? 0 : JNI.callPP(memAddress(name), ext);
    }
}
