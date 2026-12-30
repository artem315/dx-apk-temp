package com.dxlauncher.optimizer;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.util.HashSet;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Проверка совместимости патчей до запуска игры: читает классы библиотек прямо из jar в java.class.path,
 * не загружая их в JVM.
 */
public final class ClasspathProbe {
    private final String[] mEntries;

    public ClasspathProbe(String classPath) {
        mEntries = classPath == null ? new String[0] : classPath.split(File.pathSeparator);
    }

    /** Методы класса в формате name+descriptor или null, если класса нет в classpath. */
    public Set<String> methodsOf(String internalName) {
        byte[] bytes = readClass(internalName);
        if (bytes == null) return null;
        final Set<String> methods = new HashSet<>();
        new ClassReader(bytes).accept(new ClassVisitor(Opcodes.ASM9) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor, String signature, String[] exceptions) {
                methods.add(name + descriptor);
                return null;
            }
        }, ClassReader.SKIP_CODE);
        return methods;
    }

    public boolean hasMethod(String internalName, String nameAndDescriptor) {
        Set<String> methods = methodsOf(internalName);
        return methods != null && methods.contains(nameAndDescriptor);
    }

    public boolean hasClass(String internalName) {
        return readClass(internalName) != null;
    }

    private byte[] readClass(String internalName) {
        String entryName = internalName + ".class";
        for (String path : mEntries) {
            File file = new File(path);
            if (file.isDirectory()) {
                File cls = new File(file, entryName);
                if (cls.isFile()) {
                    try (InputStream in = new java.io.FileInputStream(cls)) {
                        return readAll(in);
                    } catch (IOException ignored) {
                    }
                }
                continue;
            }
            if (!file.isFile() || !path.endsWith(".jar")) continue;
            try (ZipFile zip = new ZipFile(file)) {
                ZipEntry entry = zip.getEntry(entryName);
                if (entry == null) continue;
                try (InputStream in = zip.getInputStream(entry)) {
                    return readAll(in);
                }
            } catch (IOException ignored) {
            }
        }
        return null;
    }

    static byte[] readAll(InputStream in) throws IOException {
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        byte[] buf = new byte[16384];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        return out.toByteArray();
    }
}
