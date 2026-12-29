package local.calldock.link;

import android.security.keystore.*;
import java.security.*;
import java.security.spec.ECGenParameterSpec;
import java.security.cert.X509Certificate;
import java.net.*;
import java.util.*;
import javax.net.ssl.*;
import javax.security.auth.x500.X500Principal;

final class Identity {
    private static final String ALIAS="calldock-link-v21";
    static synchronized KeyStore keys() throws Exception {
        KeyStore k=KeyStore.getInstance("AndroidKeyStore");k.load(null);
        if(!k.containsAlias(ALIAS)) {
            KeyPairGenerator gen=KeyPairGenerator.getInstance("EC","AndroidKeyStore");
            gen.initialize(new KeyGenParameterSpec.Builder(ALIAS,KeyProperties.PURPOSE_SIGN|KeyProperties.PURPOSE_VERIFY)
                .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                // Android TLS signs a digest already computed by Conscrypt.
                .setDigests(KeyProperties.DIGEST_NONE,KeyProperties.DIGEST_SHA256,KeyProperties.DIGEST_SHA384,KeyProperties.DIGEST_SHA512)
                .setCertificateSubject(new X500Principal("CN=CallDock Link"))
                .setCertificateNotAfter(new Date(System.currentTimeMillis()+315360000000L)).build());
            gen.generateKeyPair();
        }
        return k;
    }
    static String pin() throws Exception {return Link.hash(keys().getCertificate(ALIAS).getEncoded());}
    static SSLContext context() throws Exception {
        KeyStore k=keys();
        final X509Certificate cert=(X509Certificate)k.getCertificate(ALIAS);
        final PrivateKey key=(PrivateKey)k.getKey(ALIAS,null);
        X509ExtendedKeyManager manager=new X509ExtendedKeyManager() {
            public String[] getClientAliases(String s,Principal[] p){return null;}
            public String chooseClientAlias(String[] s,Principal[] p,Socket x){return null;}
            public String[] getServerAliases(String s,Principal[] p){return s.startsWith("EC")?new String[]{ALIAS}:null;}
            public String chooseServerAlias(String s,Principal[] p,Socket x){return s.startsWith("EC")?ALIAS:null;}
            public String chooseEngineServerAlias(String s,Principal[] p,SSLEngine e){return chooseServerAlias(s,p,null);}
            public X509Certificate[] getCertificateChain(String a){return ALIAS.equals(a)?new X509Certificate[]{cert}:null;}
            public PrivateKey getPrivateKey(String a){return ALIAS.equals(a)?key:null;}
        };
        SSLContext ctx=SSLContext.getInstance("TLS");ctx.init(new KeyManager[]{manager},null,new SecureRandom());return ctx;
    }
    static String addresses(){
        LinkedHashSet<String> addr=new LinkedHashSet<>();
        try{
            for(NetworkInterface n: Collections.list(NetworkInterface.getNetworkInterfaces())){
                if(n.isLoopback()||!n.isUp())continue;
                for(InetAddress a: Collections.list(n.getInetAddresses())){
                    if(a.isAnyLocalAddress()||a.isLoopbackAddress()||a.isLinkLocalAddress()||a.isMulticastAddress())continue;
                    if(a instanceof Inet6Address && (a.getAddress()[0]&0xe0)!=0x20 && (a.getAddress()[0]&0xfe)!=0xfc)continue;
                    if(a instanceof Inet4Address && !a.isSiteLocalAddress())continue;
                    String ip=a.getHostAddress().split("%")[0];addr.add(ip);
                    if(addr.size()>=10)break;
                }
            }
        }catch(Exception ignored){}
        return android.text.TextUtils.join(" ",addr);
    }
    private Identity(){}
}
