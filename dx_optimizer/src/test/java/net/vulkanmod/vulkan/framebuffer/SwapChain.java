package net.vulkanmod.vulkan.framebuffer;

/** Поддельный SwapChain VulkanMod: число изображений меняется при пересоздании, как на Mali. */
public class SwapChain {
    public int nextImages;
    private int images;

    public SwapChain(int images) {
        this.images = images;
        this.nextImages = images;
    }

    public void recreate() {
        images = nextImages;
    }

    public int getImagesNum() {
        return images;
    }
}
