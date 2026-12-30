package com.dxlauncher.optimizer.fake;

import org.lwjgl.glfw.GLFW;
import org.lwjgl.opengl.GL20C;

/** «Игра» для теста агента: компилирует шейдер и рисует кадры с паузой ~5 мс. */
public final class FakeGame {
    public static void main(String[] args) throws Exception {
        String frag = "#version 120\nvarying vec2 texcoord;\nuniform sampler2D tex;\n"
                + "void main() {\n  texcoord = texcoord * 0.5;\n  gl_FragColor = texture2D(tex, texcoord);\n}\n";
        GL20C.glShaderSource(7, frag);
        System.out.println("SINGLE:" + GL20C.lastSource.contains("dx_in_texcoord"));
        GL20C.glShaderSource(8, new CharSequence[]{frag});
        System.out.println("ARRAY:" + GL20C.lastSource.contains("dx_in_texcoord"));
        int frames = Integer.parseInt(args[0]);
        for (int i = 0; i < frames; i++) {
            Thread.sleep(5);
            GLFW.glfwSwapBuffers(1L);
        }
        System.out.println("SWAPS:" + GLFW.swaps);
    }
}
