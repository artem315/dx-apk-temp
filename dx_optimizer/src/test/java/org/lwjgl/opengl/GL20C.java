package org.lwjgl.opengl;

/** Подделка LWJGL для теста внедрения: запоминает исходник, который «ушёл бы» в драйвер. */
public final class GL20C {
    public static String lastSource;

    public static void glShaderSource(int shader, CharSequence string) {
        lastSource = string.toString();
    }

    public static void glShaderSource(int shader, CharSequence... strings) {
        StringBuilder sb = new StringBuilder();
        for (CharSequence s : strings) sb.append(s);
        lastSource = sb.toString();
    }
}
