package com.dxlauncher.optimizer;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** Журнал агента: dx/optimizer.log в папке сборки, плюс копия в stdout (попадает в latestlog лаунчера). */
public final class DxLog {
    private static PrintWriter sWriter;

    private DxLog() {
    }

    static synchronized void open(File dir) {
        try {
            if (!dir.isDirectory() && !dir.mkdirs()) return;
            sWriter = new PrintWriter(new OutputStreamWriter(
                    new FileOutputStream(new File(dir, "optimizer.log"), false), StandardCharsets.UTF_8), true);
        } catch (Exception e) {
            sWriter = null;
        }
    }

    public static synchronized void info(String message) {
        String line = "[" + new SimpleDateFormat("HH:mm:ss", Locale.ROOT).format(new Date()) + "] [DX Optimizer] " + message;
        System.out.println(line);
        if (sWriter != null) sWriter.println(line);
    }

    public static synchronized void error(String message, Throwable t) {
        info(message + ": " + t);
        if (sWriter != null) t.printStackTrace(sWriter);
    }
}
