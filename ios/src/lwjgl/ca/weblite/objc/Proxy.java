package ca.weblite.objc;

public class Proxy {
    public Client getClient() {
        return Client.getInstance();
    }

    public Object send(String selector, Object... args) {
        return null;
    }

    public Object sendRaw(String selector, Object... args) {
        return 0L;
    }

    public Proxy sendProxy(String selector, Object... args) {
        return new Proxy();
    }

    public String sendString(String selector, Object... args) {
        return "";
    }

    public int sendInt(String selector, Object... args) {
        return 0;
    }

    public boolean sendBoolean(String selector, Object... args) {
        return false;
    }

    public double sendDouble(String selector, Object... args) {
        return 0;
    }
}
