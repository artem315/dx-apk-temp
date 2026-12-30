package com.dxlauncher.optimizer.shader;

import com.dxlauncher.optimizer.DxLog;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.util.function.BiFunction;

/**
 * Приёмник для патча shader_fix: получает id шейдера и исходник из glShaderSource, возвращает исправленный.
 * Каждое исправление пишется в dx/shader_fixes.log. При любой ошибке возвращает исходник без изменений.
 */
public final class ShaderFixerService implements BiFunction<Object, Object, Object> {
    private final File mLog;
    private int mFixedShaders;
    private int mCheckedShaders;

    public ShaderFixerService(File outputDir) {
        mLog = new File(outputDir, "shader_fixes.log");
        mLog.delete();
    }

    @Override
    public Object apply(Object shaderId, Object source) {
        try {
            if (source instanceof CharSequence) {
                return fix(shaderId, source.toString(), (CharSequence) source);
            }
            if (source instanceof CharSequence[]) {
                CharSequence[] parts = (CharSequence[]) source;
                StringBuilder joined = new StringBuilder();
                for (CharSequence p : parts) joined.append(p);
                CharSequence fixed = fix(shaderId, joined.toString(), null);
                return fixed == null ? source : new CharSequence[]{fixed};
            }
        } catch (Throwable t) {
            DxLog.error("shader_fix: error, shader left unchanged", t);
        }
        return source;
    }

    private CharSequence fix(Object shaderId, String text, CharSequence unchanged) {
        synchronized (this) {
            mCheckedShaders++;
        }
        GlslFixer.Result r = GlslFixer.fix(text);
        if (!r.changed()) return unchanged;
        synchronized (this) {
            mFixedShaders++;
            try (PrintWriter w = new PrintWriter(new OutputStreamWriter(new FileOutputStream(mLog, true), StandardCharsets.UTF_8))) {
                w.println("shader #" + shaderId + ": запись во входные переменные заменена на копии: " + r.fixedNames);
            } catch (Exception ignored) {
            }
        }
        DxLog.info("shader_fix: shader #" + shaderId + " fixed writes to inputs " + r.fixedNames);
        return r.source;
    }

    public synchronized int fixedShaders() {
        return mFixedShaders;
    }

    /** Сколько исходников шейдеров прошло через glShaderSource (изменённые и нет). */
    public synchronized int checkedShaders() {
        return mCheckedShaders;
    }
}
