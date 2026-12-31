package org.lwjgl.sdl;

public class SDLEvents {
    protected SDLEvents() {}

    public static void SDL_PumpEvents() {
        DXWindow.pump();
    }

    public static boolean SDL_PollEvent(SDL_Event event) {
        return DXWindow.poll(event);
    }

    public static void SDL_FlushEvents(int min, int max) {
        DXWindow.events.removeIf(e -> e.type >= min && e.type <= max);
    }

    public static void SDL_FlushEvent(int type) {
        SDL_FlushEvents(type, type);
    }

    public static long SDL_GetWindowFromEvent(SDL_Event event) {
        return DXWindow.active();
    }
}
