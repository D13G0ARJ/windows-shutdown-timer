package io.github.d13g0arj.apagadopro;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.os.Build;
import android.provider.Settings;

import com.getcapacitor.JSArray;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;

import org.json.JSONObject;

import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.Set;

/** Busca PCs con Apagado Pro en la red local (UDP 8791) y da el nombre del teléfono. */
@CapacitorPlugin(name = "ApagadoPro")
public class ApagadoPlugin extends Plugin {
    private static final int PUERTO_DESCUBRIR = 8791;

    @PluginMethod
    public void deviceName(PluginCall call) {
        String nombre = null;
        try { nombre = Settings.Global.getString(getContext().getContentResolver(), "device_name"); } catch (Exception ignored) {}
        if (nombre == null || nombre.trim().isEmpty()) {
            String fab = Build.MANUFACTURER == null ? "" : Build.MANUFACTURER;
            String mod = Build.MODEL == null ? "" : Build.MODEL;
            nombre = mod.toLowerCase().startsWith(fab.toLowerCase()) ? mod : (capitalizar(fab) + " " + mod).trim();
        }
        JSObject r = new JSObject();
        r.put("name", nombre);
        call.resolve(r);
    }

    private static String capitalizar(String s) {
        if (s.isEmpty()) return s;
        return Character.toUpperCase(s.charAt(0)) + s.substring(1);
    }

    /** Envía "APAGADOPRO?" por difusión UDP y junta las respuestas de los PCs. */
    @PluginMethod
    public void discover(PluginCall call) {
        final int timeout = call.getInt("timeout", 1500);
        new Thread(() -> {
            JSArray pcs = new JSArray();
            Set<String> vistos = new HashSet<>();
            try (DatagramSocket s = new DatagramSocket()) {
                s.setBroadcast(true);
                byte[] msg = "APAGADOPRO?".getBytes(StandardCharsets.US_ASCII);
                for (int intento = 0; intento < 2; intento++) {
                    for (InetAddress destino : destinos()) {
                        try { s.send(new DatagramPacket(msg, msg.length, destino, PUERTO_DESCUBRIR)); } catch (Exception ignored) {}
                    }
                }
                long fin = System.currentTimeMillis() + timeout;
                byte[] buf = new byte[2048];
                while (true) {
                    int resta = (int) (fin - System.currentTimeMillis());
                    if (resta <= 0) break;
                    s.setSoTimeout(resta);
                    DatagramPacket p = new DatagramPacket(buf, buf.length);
                    try { s.receive(p); } catch (SocketTimeoutException e) { break; }
                    try {
                        JSONObject o = new JSONObject(new String(p.getData(), 0, p.getLength(), StandardCharsets.UTF_8));
                        if (!o.has("apagadopro")) continue;
                        String id = o.optString("id");
                        if (!vistos.add(id)) continue;
                        JSObject pc = new JSObject();
                        pc.put("id", id);
                        pc.put("name", o.optString("name", "PC"));
                        pc.put("port", o.optInt("port", 8790));
                        pc.put("version", o.optString("version", ""));
                        pc.put("host", p.getAddress().getHostAddress());
                        pcs.put(pc);
                    } catch (Exception ignored) {}
                }
            } catch (Exception ignored) {}
            JSObject r = new JSObject();
            r.put("pcs", pcs);
            call.resolve(r);
        }).start();
    }

    /** Difusión general + la dirección de difusión de la red Wi-Fi actual. */
    private Set<InetAddress> destinos() {
        Set<InetAddress> out = new LinkedHashSet<>();
        try {
            ConnectivityManager cm = (ConnectivityManager) getContext().getSystemService(Context.CONNECTIVITY_SERVICE);
            Network red = cm.getActiveNetwork();
            LinkProperties lp = red == null ? null : cm.getLinkProperties(red);
            if (lp != null) {
                for (LinkAddress la : lp.getLinkAddresses()) {
                    if (!(la.getAddress() instanceof Inet4Address)) continue;
                    byte[] ip = la.getAddress().getAddress();
                    int pref = la.getPrefixLength();
                    int mask = pref == 0 ? 0 : 0xFFFFFFFF << (32 - pref);
                    int v = ((ip[0] & 0xFF) << 24) | ((ip[1] & 0xFF) << 16) | ((ip[2] & 0xFF) << 8) | (ip[3] & 0xFF);
                    int b = v | ~mask;
                    out.add(InetAddress.getByAddress(new byte[]{(byte) (b >>> 24), (byte) (b >>> 16), (byte) (b >>> 8), (byte) b}));
                }
            }
        } catch (Exception ignored) {}
        try { out.add(InetAddress.getByName("255.255.255.255")); } catch (Exception ignored) {}
        return out;
    }
}
