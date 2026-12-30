package com.dxlauncher.optimizer.patch;

import com.dxlauncher.optimizer.ClasspathProbe;
import com.dxlauncher.optimizer.DxConfig;

import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.TreeMap;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Один патч байткода. Патч сам проверяет совместимость (сигнатуры библиотек в classpath) и
 * меняет только те места, где найден точный шаблон; во всех остальных классах он ничего не делает.
 */
public abstract class Patch {
    private final AtomicInteger mApplied = new AtomicInteger();
    private final Map<String, Integer> mClasses = new TreeMap<>();
    private byte[][] mNeedles;

    /** Стабильный id: по нему лаунчер включает и выключает патч. */
    public abstract String id();

    /** null — совместим, иначе причина, по которой патч пропущен. */
    public abstract String checkCompatibility(ClasspathProbe probe, DxConfig config);

    /** Строки, которые обязаны быть в пуле констант класса: дешёвый фильтр до разбора ASM. */
    protected abstract String[] needles();

    public boolean wantsClass(String className) {
        return true;
    }

    /** Изменённые байты или null, если в классе нечего менять. */
    public abstract byte[] transform(String className, byte[] bytes);

    /** То же, но с загрузчиком класса: патчу может понадобиться прочитать соседний класс. */
    public byte[] transform(ClassLoader loader, String className, byte[] bytes) {
        return transform(className, bytes);
    }

    public boolean quickMatch(byte[] classBytes) {
        return containsAll(classBytes);
    }

    protected final boolean containsAll(byte[] classBytes) {
        if (mNeedles == null) {
            String[] n = needles();
            byte[][] arr = new byte[n.length][];
            for (int i = 0; i < n.length; i++) arr[i] = n[i].getBytes(StandardCharsets.UTF_8);
            mNeedles = arr;
        }
        for (byte[] needle : mNeedles) {
            if (indexOf(classBytes, needle) < 0) return false;
        }
        return true;
    }

    public final void recordApplied(String className, int sites) {
        mApplied.addAndGet(sites);
        synchronized (mClasses) {
            mClasses.put(className, sites);
        }
    }

    public final int appliedSites() {
        return mApplied.get();
    }

    public final Map<String, Integer> appliedClasses() {
        synchronized (mClasses) {
            return new TreeMap<>(mClasses);
        }
    }

    protected static boolean contains(byte[] haystack, String text) {
        return indexOf(haystack, text.getBytes(StandardCharsets.UTF_8)) >= 0;
    }

    static int indexOf(byte[] haystack, byte[] needle) {
        outer:
        for (int i = 0, last = haystack.length - needle.length; i <= last; i++) {
            for (int j = 0; j < needle.length; j++) {
                if (haystack[i + j] != needle[j]) continue outer;
            }
            return i;
        }
        return -1;
    }
}
