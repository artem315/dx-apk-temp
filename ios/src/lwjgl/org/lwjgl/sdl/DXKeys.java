package org.lwjgl.sdl;

import java.util.HashMap;
import java.util.Map;

/** Соответствие клавиш GLFW и SDL3. */
final class DXKeys {
    private static final int[] TO_SDL = new int[349];
    private static final Map<Integer, String> NAMES = new HashMap<>();

    private DXKeys() {}

    static {
        for (int i = 0; i < 26; i++) TO_SDL[65 + i] = 4 + i;
        for (int i = 1; i < 10; i++) TO_SDL[48 + i] = 29 + i;
        for (int i = 0; i < 12; i++) TO_SDL[290 + i] = 58 + i;
        for (int i = 0; i < 12; i++) TO_SDL[302 + i] = 104 + i;
        for (int i = 1; i < 10; i++) TO_SDL[320 + i] = 88 + i;
        int[] rest = {
            48, 39, 32, 44, 39, 52, 44, 54, 45, 45, 46, 55, 47, 56, 59, 51, 61, 46, 91, 47, 92, 49, 93, 48, 96, 53, 161, 100,
            256, 41, 257, 40, 258, 43, 259, 42, 260, 73, 261, 76, 262, 79, 263, 80, 264, 81, 265, 82, 266, 75, 267, 78, 268, 74, 269, 77,
            280, 57, 281, 71, 282, 83, 283, 70, 284, 72,
            320, 98, 330, 99, 331, 84, 332, 85, 333, 86, 334, 87, 335, 88, 336, 103,
            340, 225, 341, 224, 342, 226, 343, 227, 344, 229, 345, 228, 346, 230, 347, 231, 348, 101
        };
        for (int i = 0; i < rest.length; i += 2) TO_SDL[rest[i]] = rest[i + 1];

        String[] names = {
            "40", "Return", "41", "Escape", "42", "Backspace", "43", "Tab", "44", "Space", "57", "CapsLock",
            "70", "PrintScreen", "71", "ScrollLock", "72", "Pause", "73", "Insert", "74", "Home", "75", "PageUp",
            "76", "Delete", "77", "End", "78", "PageDown", "79", "Right", "80", "Left", "81", "Down", "82", "Up",
            "83", "Numlock", "84", "Keypad /", "85", "Keypad *", "86", "Keypad -", "87", "Keypad +", "88", "Keypad Enter",
            "98", "Keypad 0", "99", "Keypad .", "100", "\\", "101", "Application", "103", "Keypad =",
            "224", "Left Ctrl", "225", "Left Shift", "226", "Left Alt", "227", "Left GUI",
            "228", "Right Ctrl", "229", "Right Shift", "230", "Right Alt", "231", "Right GUI"
        };
        for (int i = 0; i < names.length; i += 2) {
            int scancode = Integer.parseInt(names[i]);
            NAMES.put(keycode(scancode), names[i + 1]);
        }
        for (int i = 1; i < 10; i++) NAMES.put(keycode(88 + i), "Keypad " + i);
        for (int i = 0; i < 12; i++) {
            NAMES.put(keycode(58 + i), "F" + (i + 1));
            NAMES.put(keycode(104 + i), "F" + (i + 13));
        }
    }

    static int scancode(int glfw) {
        return glfw > 0 && glfw < TO_SDL.length ? TO_SDL[glfw] : 0;
    }

    /** Код символа для печатаемых клавиш, иначе скан-код с 30-м битом. */
    static int keycode(int scancode) {
        if (scancode <= 0 || scancode >= 512) return 0;
        if (scancode >= 4 && scancode < 30) return 'a' + scancode - 4;
        if (scancode >= 30 && scancode < 39) return '1' + scancode - 30;
        switch (scancode) {
            case 39: return '0';
            case 40: return '\r';
            case 41: return 27;
            case 42: return 8;
            case 43: return '\t';
            case 44: return ' ';
            case 45: return '-';
            case 46: return '=';
            case 47: return '[';
            case 48: return ']';
            case 49: return '\\';
            case 51: return ';';
            case 52: return '\'';
            case 53: return '`';
            case 54: return ',';
            case 55: return '.';
            case 56: return '/';
            case 76: return 127;
            case 100: return '<';
            default: return scancode | 1 << 30;
        }
    }

    static String name(int key) {
        String name = NAMES.get(key);
        if (name != null) return name;
        return key > 32 && key < 127 ? String.valueOf((char) key).toUpperCase() : "";
    }
}
