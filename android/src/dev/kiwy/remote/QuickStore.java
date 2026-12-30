package dev.kiwy.remote;

import android.content.*;
import android.graphics.Bitmap;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import java.util.*;
import org.json.*;
import static dev.kiwy.remote.PairAPI.json;

/** The service identity lives separately from the non-secret, local address book. */
final class QuickStore {
    private final Context app;
    final SharedPreferences prefs;
    private final String prefix,proof,grant,lockWait;
    private final String scope;
    QuickStore(Context context,String origin){
        app=context.getApplicationContext();
        prefs=app.getSharedPreferences("quick",Context.MODE_PRIVATE);
        scope=DirectCode.hash(origin);prefix="peer/"+scope+"/";
        proof="verified/"+scope+"/";grant="accept/"+scope+"/";lockWait="wait/"+scope+"/";
    }
    // Called on the socket thread only. A lost keystore key must never silently change the device number.
    String secret()throws GeneralSecurityException,IOException{return secret(prefs,scope);}
    // Service and activity have different QuickStore instances, even for the same identity.
    private static synchronized String secret(SharedPreferences prefs,String scope)throws GeneralSecurityException,IOException{
        String alias="kiwy.quick."+scope;
        KeyStore ks=KeyStore.getInstance("AndroidKeyStore");ks.load(null);
        String value=prefs.getString("device/"+scope,null);
        SecretKey key=(SecretKey)ks.getKey(alias,null);
        if(key==null){
            if(value!=null)throw new GeneralSecurityException();
            KeyGenerator gen=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            gen.init(new KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
            key=gen.generateKey();
        }
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        if(value==null){
            byte[] bytes=new byte[32];new SecureRandom().nextBytes(bytes);
            cipher.init(Cipher.ENCRYPT_MODE,key);
            cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
            String record=Base64.getEncoder().encodeToString(cipher.getIV())+"."+Base64.getEncoder().encodeToString(cipher.doFinal(bytes));
            if(!prefs.edit().putString("device/"+scope,record).commit())throw new IOException();
            return DirectCode.hex(bytes);
        }
        String[] fields=value.split("\\.",-1);
        if(fields.length!=2)throw new GeneralSecurityException();
        cipher.init(Cipher.DECRYPT_MODE,key,new GCMParameterSpec(128,Base64.getDecoder().decode(fields[0])));
        cipher.updateAAD(scope.getBytes(StandardCharsets.UTF_8));
        byte[] bytes=cipher.doFinal(Base64.getDecoder().decode(fields[1]));
        if(bytes.length!=32)throw new GeneralSecurityException();
        return DirectCode.hex(bytes);
    }
    // Display only. Identity checks and auto-accept still use the authenticated hello.
    void receivedNumber(String id){prefs.edit().putString("number/"+scope,id).apply();}
    String knownNumber(){
        String value=prefs.getString("number/"+scope,"");
        if(value.matches("[0-9]{12}"))return value;
        // Before 0.20.2 the verified binding was the only offline record of our number.
        for(QuickProfile profile:list()){
            String bound=localFor(profile);
            if(bound!=null)return bound;
        }
        return null;
    }
    QuickProfile find(String id){
        String entry=prefs.getString(prefix+id,null);
        if(entry==null)return null;
        try{
            JSONObject o=new JSONObject(entry);
            QuickProfile p=new QuickProfile(id,o.getString("tag"),o.getString("name"),o.getString("platform"));
            p.videoProfile=o.optString("videoProfile");
            p.alias=o.optString("alias");p.saved=o.optBoolean("saved");p.time=o.optLong("time");
            return p;
        }catch(Exception unreadable){throw new IllegalStateException("No se pudo verificar la identidad guardada.");}
    }
    void check(QuickProfile peer){
        QuickProfile old=find(peer.id);
        if(old==null)return;
        if(!peer.tag.equals(old.tag))throw new IllegalStateException("Cambió la identidad del número. Verifica con su dueño antes de olvidar el registro anterior.");
        peer.alias=old.alias;peer.saved=old.saved;peer.videoProfile=old.videoProfile;
    }
    // Older history entries lack both records, so existing installations always ask.
    void verified(QuickProfile peer,String localId,String localTag){
        String bound=QuickTrust.binding(scope,localId,localTag,peer);
        SharedPreferences.Editor change=prefs.edit().putString(proof+peer.id,bound);
        if(!bound.equals(prefs.getString(grant+peer.id,null)))change.remove(grant+peer.id).remove(lockWait+peer.id);
        change.apply();remember(peer);
    }
    String proofFor(QuickProfile peer){return prefs.getString(proof+peer.id,null);}
    String localFor(QuickProfile peer){return QuickTrust.boundLocal(scope,peer,proofFor(peer));}
    boolean enabled(QuickProfile peer){
        String bound=proofFor(peer);
        return QuickTrust.boundLocal(scope,peer,bound)!=null && bound.equals(prefs.getString(grant+peer.id,null));
    }
    boolean allow(QuickProfile peer,String checkedProof){
        return allow(peer,checkedProof,false);
    }
    boolean allow(QuickProfile peer,String checkedProof,boolean wait){
        QuickProfile stored=find(peer.id);
        if(stored==null || !stored.tag.equals(peer.tag) || QuickTrust.boundLocal(scope,stored,checkedProof)==null ||
           !checkedProof.equals(proofFor(stored)))return false;
        String known=knownNumber();
        if(known!=null && !known.equals(localFor(stored)))return false;
        SharedPreferences.Editor edit=prefs.edit().putString(grant+peer.id,checkedProof);
        if(wait)edit.putString(lockWait+peer.id,checkedProof);
        else edit.remove(lockWait+peer.id);
        return edit.commit();
    }
    boolean waitOnLock(QuickProfile peer){
        if(peer==null)return false;
        QuickProfile stored=find(peer.id);
        return stored!=null && stored.tag.equals(peer.tag) && enabled(stored) &&
            proofFor(stored).equals(prefs.getString(lockWait+peer.id,null)) &&
            localFor(stored).equals(knownNumber());
    }
    void revoke(QuickProfile peer){prefs.edit().remove(grant+peer.id).remove(lockWait+peer.id).commit();}
    QuickTrust.Decision decision(QuickProfile caller,String localId,String localTag,boolean incoming,boolean listening){
        return QuickTrust.decide(scope,localId,localTag,find(caller.id),caller,proofFor(caller),
            prefs.getString(grant+caller.id,null),incoming,listening);
    }
    void invalidate(QuickProfile peer){
        prefs.edit().remove(grant+peer.id).remove(lockWait+peer.id).remove(proof+peer.id).commit();
    }
    void remember(QuickProfile peer){
        prefs.edit().putString(prefix+peer.id,json("tag",peer.tag,"platform",peer.platform,"name",peer.name,
            "alias",peer.alias,"saved",peer.saved,"time",peer.time,"videoProfile",peer.videoProfile).toString()).apply();
    }
    List<QuickProfile> list(){
        List<QuickProfile> result=new ArrayList<>();
        for(String key:prefs.getAll().keySet())if(key.startsWith(prefix)){
            try{result.add(find(key.substring(prefix.length())));}catch(IllegalStateException ignored){}
        }
        result.sort((a,b)->a.saved!=b.saved?(a.saved?-1:1):Long.compare(b.time,a.time));return result;
    }
    File image(QuickProfile p){return new File(app.getNoBackupFilesDir(),"peer-"+scope+"-"+p.tag+".jpg");}
    void forget(QuickProfile p){prefs.edit().remove(prefix+p.id).remove(proof+p.id).remove(grant+p.id).remove(lockWait+p.id).commit();new AtomicFile(image(p)).delete();}
    void clear(){
        SharedPreferences.Editor editor=prefs.edit();
        for(String key:prefs.getAll().keySet())if(key.startsWith(prefix) || key.startsWith(proof) || key.startsWith(grant) || key.startsWith(lockWait))editor.remove(key);
        editor.commit();
        File[] files=app.getNoBackupFilesDir().listFiles((d,n)->n.startsWith("peer-"+scope+"-"));
        if(files!=null)for(File f:files)f.delete();
    }
    void thumbnail(QuickProfile peer,Bitmap frame)throws IOException{
        QuickProfile recorded=find(peer.id);
        if(recorded==null || !recorded.saved || !recorded.tag.equals(peer.tag))throw new IOException();
        AtomicFile photo=new AtomicFile(image(peer));FileOutputStream file=photo.startWrite();
        try{
            if(!frame.compress(Bitmap.CompressFormat.JPEG,75,file))throw new IOException();
            photo.finishWrite(file);
        }catch(IOException|RuntimeException e){photo.failWrite(file);throw e;}
    }
}
