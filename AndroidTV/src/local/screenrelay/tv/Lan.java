package local.screenrelay.tv;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.LinkAddress;
import android.net.Network;
import android.net.NetworkCapabilities;

import java.io.IOException;
import java.net.Inet6Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.UnknownHostException;

/** Numeric manual input only. Never resolve a user-entered address through DNS. */
final class Lan {
    static InetAddress parse(String text) {
        String[] parts = text.split("\\.", -1);
        if (parts.length != 4) return null;
        byte[] address = new byte[4];
        for (int i = 0; i < 4; ++i) {
            if (!parts[i].matches("[0-9]{1,3}")) return null;
            int number = Integer.parseInt(parts[i]);
            if (number > 255) return null;
            address[i] = (byte) number;
        }
        try {
            return InetAddress.getByAddress(address);
        } catch (UnknownHostException e) {
            return null;
        }
    }

    private static boolean sameSubnet(byte[] local, byte[] destination, int bits) {
        if (local.length != destination.length || bits <= 0 || bits > local.length * 8) return false;
        for (int i = 0; bits > 0; i++, bits -= 8) {
            int mask = 255 << Math.max(0, 8 - bits);
            if (((local[i] ^ destination[i]) & mask) != 0) return false;
        }
        return true;
    }

    // Constrain the socket to the active Wi-Fi/Ethernet network and check the actual
    // subnet, even when DNS-SD returns a publicly routable address or a VPN is active.
    @SuppressWarnings("deprecation")
    static InetAddress bind(Context context, java.net.Socket socket, InetAddress peer) throws IOException {
        if (peer.isLoopbackAddress() || peer.isAnyLocalAddress() || peer.isMulticastAddress()) {
            throw new IOException("Invalid peer");
        }
        ConnectivityManager manager = (ConnectivityManager)
                context.getSystemService(Context.CONNECTIVITY_SERVICE);
        Network active = manager.getActiveNetwork();
        // A LAN without an Internet gateway can be connected but have no default network.
        // If a default network exists, honour that choice, including the VPN restriction.
        Network[] candidates = active == null ? manager.getAllNetworks() : new Network[]{active};
        for (Network network : candidates) {
            InetAddress destination = onLink(manager, network, peer);
            if (destination != null) {
                network.bindSocket(socket);
                return destination;
            }
        }
        throw new IOException("Not on the local link");
    }

    private static InetAddress onLink(ConnectivityManager manager, Network network, InetAddress peer)
            throws IOException {
        NetworkCapabilities caps = manager.getNetworkCapabilities(network);
        if (caps == null || caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                || caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
                || !(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                    || caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) {
            return null;
        }
        LinkProperties properties = manager.getLinkProperties(network);
        if (properties == null) return null;
        for (LinkAddress entry : properties.getLinkAddresses()) {
            InetAddress local = entry.getAddress();
            if (peer.equals(local) || !sameSubnet(local.getAddress(), peer.getAddress(), entry.getPrefixLength())) continue;
            if (peer instanceof Inet6Address && peer.isLinkLocalAddress()) {
                String name = properties.getInterfaceName();
                NetworkInterface nic = name == null ? null : NetworkInterface.getByName(name);
                if (nic == null) continue;
                return Inet6Address.getByAddress(null, peer.getAddress(), nic.getIndex());
            }
            return peer;
        }
        return null;
    }
}
