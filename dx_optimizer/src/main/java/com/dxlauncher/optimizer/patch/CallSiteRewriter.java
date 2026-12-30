package com.dxlauncher.optimizer.patch;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

/**
 * Общий механизм для патчей «заменить вызов метода X на код Y» в любом классе.
 * Новые ветвления не добавляются, поэтому кадры StackMapTable остаются корректными и не пересчитываются.
 */
abstract class CallSiteRewriter {
    private int mSites;

    /** true — вызов заменён (код уже записан в mv), false — оставить как есть. */
    protected abstract boolean rewrite(MethodVisitor mv, int opcode, String owner, String name, String descriptor, boolean isInterface);

    byte[] run(byte[] bytes) {
        mSites = 0;
        ClassReader reader = new ClassReader(bytes);
        ClassWriter writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                MethodVisitor target = super.visitMethod(access, name, descriptor, signature, exceptions);
                return new MethodVisitor(Opcodes.ASM9, target) {
                    @Override
                    public void visitMethodInsn(int opcode, String owner, String mName, String mDesc, boolean itf) {
                        if (rewrite(mv, opcode, owner, mName, mDesc, itf)) {
                            mSites++;
                        } else {
                            super.visitMethodInsn(opcode, owner, mName, mDesc, itf);
                        }
                    }
                };
            }
        }, 0);
        return mSites == 0 ? null : writer.toByteArray();
    }

    int sites() {
        return mSites;
    }
}
