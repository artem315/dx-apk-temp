package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Пропуск инициализации озвучки (com.mojang:text2speech).
 *
 * <p>На «Linux» библиотека пытается через JNA загрузить libflite. На Android её нет: попытка
 * только тратит время запуска и пишет исключение в лог, после чего всё равно выбирается NarratorDummy.
 * Патч сразу создаёт NarratorDummy. Озвучка на Android и так недоступна, поведение игры не меняется.
 */
public final class NarratorPatch extends Patch {
    static final String NARRATOR = "com/mojang/text2speech/Narrator";
    static final String DUMMY = "com/mojang/text2speech/NarratorDummy";
    static final String GET_DESC = "()Lcom/mojang/text2speech/Narrator;";

    @Override
    public String id() {
        return "narrator_off";
    }

    @Override
    public String checkCompatibility(ClasspathProbe probe, DxConfig config) {
        if (!probe.hasMethod(NARRATOR, "getNarrator" + GET_DESC)) return "в этой версии нет Narrator.getNarrator()";
        if (!probe.hasMethod(DUMMY, "<init>()V")) return "в этой версии нет NarratorDummy";
        return null;
    }

    @Override
    protected String[] needles() {
        return new String[]{NARRATOR, "getNarrator"};
    }

    @Override
    public boolean wantsClass(String className) {
        return !className.startsWith("com/mojang/text2speech/");
    }

    @Override
    public byte[] transform(String className, byte[] bytes) {
        CallSiteRewriter rewriter = new CallSiteRewriter() {
            @Override
            protected boolean rewrite(MethodVisitor mv, int opcode, String owner, String name, String descriptor, boolean itf) {
                if (opcode != Opcodes.INVOKESTATIC || !NARRATOR.equals(owner) || !"getNarrator".equals(name) || !GET_DESC.equals(descriptor)) {
                    return false;
                }
                mv.visitTypeInsn(Opcodes.NEW, DUMMY);
                mv.visitInsn(Opcodes.DUP);
                mv.visitMethodInsn(Opcodes.INVOKESPECIAL, DUMMY, "<init>", "()V", false);
                return true;
            }
        };
        byte[] out = rewriter.run(bytes);
        if (out != null) recordApplied(className, rewriter.sites());
        return out;
    }
}
