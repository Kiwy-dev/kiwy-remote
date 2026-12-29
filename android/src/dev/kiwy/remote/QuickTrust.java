package dev.kiwy.remote;

/** The grant is local, directional and separate from both the display name and the last call. */
final class QuickTrust {
    enum Decision { ASK, ACCEPT, REJECT }
    private QuickTrust(){}

    static String binding(String scope,String localId,String localTag,QuickProfile remote){
        if(scope==null || !scope.matches("[0-9a-f]{64}") || localTag==null ||
           !QuickProfile.number(localTag).equals(localId) || localId.equals(remote.id))
            throw new IllegalArgumentException();
        return "v1:"+scope+":"+localId+":"+localTag+":"+remote.id+":"+remote.tag;
    }
    static String boundLocal(String scope,QuickProfile remote,String proof){
        if(remote==null || !remote.saved || remote.time<=0 || proof==null)return null;
        String[] parts=proof.split(":",-1);
        if(parts.length!=6)return null;
        try{return binding(scope,parts[2],parts[3],remote).equals(proof)?parts[2]:null;}
        catch(IllegalArgumentException invalid){return null;}
    }
    static Decision decide(String scope,String localId,String localTag,QuickProfile stored,QuickProfile caller,
                           String verified,String permission,boolean incoming,boolean listening){
        if(!incoming || !listening || permission==null)return Decision.ASK;
        if(stored==null || !stored.id.equals(caller.id) || !stored.tag.equals(caller.tag) ||
           boundLocal(scope,stored,verified)==null || !permission.equals(verified))return Decision.REJECT;
        try{return permission.equals(binding(scope,localId,localTag,caller))?Decision.ACCEPT:Decision.REJECT;}
        catch(IllegalArgumentException invalid){return Decision.REJECT;}
    }
}
