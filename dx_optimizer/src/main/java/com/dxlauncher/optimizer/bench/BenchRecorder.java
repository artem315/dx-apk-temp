package com.dxlauncher.optimizer.bench;

import com.dxlauncher.optimizer.DxConfig;
import com.dxlauncher.optimizer.DxLog;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.lang.management.GarbageCollectorMXBean;
import java.lang.management.ManagementFactory;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.function.LongConsumer;
import java.util.function.Supplier;

/**
 * Записывает время каждого кадра и раз в 10 секунд (и при выходе) сохраняет статистику сессии в JSON.
 * Все значения измеряются в этой JVM — никаких оценок «на глаз».
 */
public final class BenchRecorder implements LongConsumer {
    /** Гистограмма времени кадра с шагом 0.05 мс до 500 мс: O(1) на кадр, без блокировок и больших массивов. */
    private static final int BUCKETS = 10_000;
    private static final double BUCKET_MS = 0.05;

    private final DxConfig mConfig;
    /** Первые секунды после первого кадра — загрузка, они не входят в FPS. */
    private final long mWarmupNs;
    private final File mFile;
    private final long mJvmStartMs;
    private final Supplier<String> mOptimizations;

    private final int[] mHistogram = new int[BUCKETS + 1];
    private volatile long mCount;
    private volatile double mTotalMs;
    private double mMaxMs;
    private volatile long mFirstFrameNs;
    private volatile long mFirstFrameWallMs;
    private long mLastNs;
    private long mPeakHeap;

    public BenchRecorder(DxConfig config, Supplier<String> optimizationsJson) {
        mConfig = config;
        mOptimizations = optimizationsJson;
        mWarmupNs = config.benchWarmupMs * 1_000_000L;
        File dir = new File(config.outputDir, "benchmarks");
        dir.mkdirs();
        String stamp = new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.ROOT).format(new Date());
        mFile = new File(dir, "bench_" + stamp + ".json");
        long start;
        try {
            start = ManagementFactory.getRuntimeMXBean().getStartTime();
        } catch (Throwable t) {
            start = System.currentTimeMillis();
        }
        mJvmStartMs = start;
    }

    public void start() {
        Thread writer = new Thread(() -> {
            while (true) {
                try {
                    Thread.sleep(15_000);
                } catch (InterruptedException e) {
                    return;
                }
                save();
            }
        }, "DX-Benchmark");
        writer.setDaemon(true);
        writer.setPriority(Thread.MIN_PRIORITY);
        writer.start();
        Runtime.getRuntime().addShutdownHook(new Thread(this::save, "DX-Benchmark-final"));
    }

    /** Вызывается из потока отрисовки перед каждым показом кадра. */
    @Override
    public void accept(long now) {
        if (mFirstFrameNs == 0) {
            mFirstFrameWallMs = System.currentTimeMillis();
            mFirstFrameNs = now;
            mLastNs = now;
            return;
        }
        double ms = (now - mLastNs) / 1_000_000.0;
        mLastNs = now;
        if (now - mFirstFrameNs < mWarmupNs) return;
        int bucket = (int) (ms / BUCKET_MS);
        mHistogram[Math.min(bucket, BUCKETS)]++;
        if (ms > mMaxMs) mMaxMs = ms;
        mTotalMs += ms;
        mCount++;
    }

    public void save() {
        try {
            int[] hist = mHistogram.clone();
            long count = 0;
            for (int h : hist) count += h;
            double total = mTotalMs;

            Runtime rt = Runtime.getRuntime();
            long used = rt.totalMemory() - rt.freeMemory();
            mPeakHeap = Math.max(mPeakHeap, used);
            long gcCount = 0;
            long gcTime = 0;
            List<GarbageCollectorMXBean> gcs = ManagementFactory.getGarbageCollectorMXBeans();
            StringBuilder gcNames = new StringBuilder();
            for (GarbageCollectorMXBean gc : gcs) {
                gcCount += Math.max(0, gc.getCollectionCount());
                gcTime += Math.max(0, gc.getCollectionTime());
                if (gcNames.length() > 0) gcNames.append(", ");
                gcNames.append(gc.getName());
            }

            StringBuilder j = new StringBuilder("{\n");
            field(j, "format", 1);
            field(j, "file", mFile.getName());
            field(j, "profile", mConfig.profile);
            field(j, "renderer", mConfig.renderer);
            field(j, "javaVersion", System.getProperty("java.version"));
            field(j, "javaVm", System.getProperty("java.vm.name"));
            field(j, "cpuCores", rt.availableProcessors());
            field(j, "gc", gcNames.toString());
            field(j, "jvmStartEpochMs", mJvmStartMs);
            field(j, "firstFrameMs", mFirstFrameNs == 0 ? -1 : mFirstFrameWallMs - mJvmStartMs);
            field(j, "frames", count);
            if (count > 0 && total > 0) {
                field(j, "durationSec", round(total / 1000.0));
                field(j, "avgFps", round(count * 1000.0 / total));
                field(j, "avgFrameMs", round(total / count));
                field(j, "p99FrameMs", round(percentileMs(hist, count, 0.99)));
                field(j, "maxFrameMs", round(mMaxMs));
                // 1% low: средний FPS по 1% самых долгих кадров; нужно хотя бы 1000 кадров (10 в выборке).
                field(j, "low1Fps", count >= 1000 ? round(low1Fps(hist, count)) : -1);
            }
            field(j, "heapMaxMb", rt.maxMemory() / 1048576);
            field(j, "heapUsedMb", used / 1048576);
            field(j, "heapPeakMb", mPeakHeap / 1048576);
            field(j, "gcCount", gcCount);
            field(j, "gcTimeMs", gcTime);
            j.append("  \"optimizations\": ").append(mOptimizations.get()).append('\n');
            j.append("}\n");
            File tmp = new File(mFile.getPath() + ".tmp");
            try (Writer w = new OutputStreamWriter(new FileOutputStream(tmp), StandardCharsets.UTF_8)) {
                w.write(j.toString());
            }
            if (!tmp.renameTo(mFile)) {
                mFile.delete();
                tmp.renameTo(mFile);
            }
        } catch (Throwable t) {
            DxLog.error("benchmark: failed to save results", t);
        }
    }

    static double bucketMs(int bucket) {
        return (bucket + 0.5) * BUCKET_MS;
    }

    static double percentileMs(int[] hist, long count, double q) {
        long target = (long) Math.ceil(count * q);
        long seen = 0;
        for (int b = 0; b < hist.length; b++) {
            seen += hist[b];
            if (seen >= target) return bucketMs(b);
        }
        return bucketMs(hist.length - 1);
    }

    static double low1Fps(int[] hist, long count) {
        long worst = Math.max(1, count / 100);
        long taken = 0;
        double sum = 0;
        for (int b = hist.length - 1; b >= 0 && taken < worst; b--) {
            long take = Math.min(hist[b], worst - taken);
            sum += take * bucketMs(b);
            taken += take;
        }
        return 1000.0 * taken / sum;
    }

    private static double round(double v) {
        return Math.round(v * 100.0) / 100.0;
    }

    private static void field(StringBuilder j, String key, Object value) {
        j.append("  \"").append(key).append("\": ");
        if (value instanceof Number) j.append(value);
        else j.append('"').append(escape(String.valueOf(value))).append('"');
        j.append(",\n");
    }

    public static String escape(String s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n");
    }
}
