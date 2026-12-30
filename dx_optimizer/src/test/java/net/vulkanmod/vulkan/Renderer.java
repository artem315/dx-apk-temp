package net.vulkanmod.vulkan;

import net.vulkanmod.vulkan.framebuffer.SwapChain;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;

/** Поддельный Renderer с тем же порядком создания и удаления объектов синхронизации, что в VulkanMod 0.6.8. */
public class Renderer {
    static final Set<Long> ALIVE = new HashSet<>();
    static long sNext = 1;

    private final SwapChain swapChain;
    private final int framesNum;
    private ArrayList<Long> imageAvailableSemaphores;
    private ArrayList<Long> renderFinishedSemaphores;
    private ArrayList<Long> inFlightFences;

    Renderer(int frames, int images) {
        framesNum = frames;
        swapChain = new SwapChain(images);
        createSyncObjects();
    }

    private static long create() {
        long h = sNext++;
        ALIVE.add(h);
        return h;
    }

    private static void destroy(long h) {
        if (!ALIVE.remove(h)) throw new IllegalStateException("double destroy " + h);
    }

    private void createSyncObjects() {
        imageAvailableSemaphores = new ArrayList<>(framesNum);
        inFlightFences = new ArrayList<>(framesNum);
        renderFinishedSemaphores = new ArrayList<>(swapChain.getImagesNum());
        for (int i = 0; i < framesNum; i++) {
            imageAvailableSemaphores.add(create());
            inFlightFences.add(create());
        }
        for (int i = 0; i < swapChain.getImagesNum(); i++) renderFinishedSemaphores.add(create());
    }

    private void destroySyncObjects() {
        for (int i = 0; i < framesNum; i++) {
            destroy(inFlightFences.get(i));
            destroy(imageAvailableSemaphores.get(i));
        }
        for (int i = 0; i < swapChain.getImagesNum(); i++) destroy(renderFinishedSemaphores.get(i));
    }

    private void recreateSwapChain(int images) {
        swapChain.nextImages = images;
        swapChain.recreate();
        destroySyncObjects();
        createSyncObjects();
    }

    /** 2 кадра в полёте, swapchain 6 → 7 → 4 изображений. Живых объектов в конце: 2 * 2 + 4. */
    public static void main(String[] args) {
        Renderer r = new Renderer(2, 6);
        r.recreateSwapChain(7);
        r.recreateSwapChain(4);
        System.out.println("ALIVE:" + ALIVE.size() + " SEMAPHORES:" + r.renderFinishedSemaphores.size());
    }
}
