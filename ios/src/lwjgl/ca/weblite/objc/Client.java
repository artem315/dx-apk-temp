package ca.weblite.objc;

/**
 * DX Launcher: заглушка java-objc-bridge. Minecraft считает систему macOS и меняет через неё значок и меню окна,
 * а на iOS нет ни NSApplication, ни подходящей нативной части. Пустой ответ означает «меню нет».
 */
public class Client {
    private static final Client INSTANCE = new Client();

    public static Client getInstance() {
        return INSTANCE;
    }

    public static Client getRawClient() {
        return INSTANCE;
    }

    public Object send(String receiver, String selector, Object... args) {
        return null;
    }

    public Proxy sendProxy(String receiver, String selector, Object... args) {
        return new Proxy();
    }
}
