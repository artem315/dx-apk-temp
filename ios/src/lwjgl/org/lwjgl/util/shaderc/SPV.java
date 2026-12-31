package org.lwjgl.util.shaderc;

import org.lwjgl.PointerBuffer;
import org.lwjgl.system.JNI;
import org.lwjgl.system.MemoryUtil;

import java.nio.IntBuffer;

/** DX Launcher: проверка SPIR-V из LWJGL 3.4 для Minecraft 26.4. Функции есть внутри libshaderc. */
public class SPV {
    private static final long
        CREATE = Shaderc.getLibrary().getFunctionAddress("spvContextCreate"),
        DESTROY = Shaderc.getLibrary().getFunctionAddress("spvContextDestroy"),
        VALIDATE = Shaderc.getLibrary().getFunctionAddress("spvValidateBinary");

    protected SPV() {}

    // spvContextCreate принимает номер окружения, invokePP передаёт его в том же регистре.
    public static long spvContextCreate(int env) {
        return CREATE == 0 ? 0 : JNI.invokePP(env, CREATE);
    }

    public static void spvContextDestroy(long context) {
        if (context != 0) JNI.invokePV(context, DESTROY);
    }

    /** Без библиотеки проверки шейдер пропускается дальше: ошибку в нём покажет сам драйвер. */
    public static int spvValidateBinary(long context, IntBuffer words, PointerBuffer diagnostic) {
        if (context == 0 || VALIDATE == 0) return 0;
        return JNI.invokePPPPI(context, MemoryUtil.memAddress(words), words.remaining(), MemoryUtil.memAddressSafe(diagnostic), VALIDATE);
    }
}
