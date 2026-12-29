package dev.kiwy.remote;

import static dev.kiwy.remote.QuickTrust.Decision.*;

final class QuickTrustTest {
    private static String tag(int prefix,char padding){
        return String.format(java.util.Locale.ROOT,"%012x",prefix)+String.valueOf(padding).repeat(52);
    }
    public static void main(String[] args){
        String origin=DirectCode.hash("https://one.example"),other=DirectCode.hash("https://two.example");
        String local=tag(701,'a'),remote=tag(702,'b'),number=QuickProfile.number(local);
        QuickProfile device=new QuickProfile(QuickProfile.number(remote),remote,"Oficina","windows");
        QuickProfile caller=new QuickProfile(device.id,device.tag,"Otro nombre","windows");
        String proof=QuickTrust.binding(origin,number,local,device);
        // Old records cannot opt in by migration. A verified recent must also be saved.
        device.saved=true;device.time=123;
        assert QuickTrust.boundLocal(origin,device,null)==null;
        assert QuickTrust.decide(origin,number,local,device,caller,null,null,true,true)==ASK;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,null,true,true)==ASK;
        assert QuickTrust.decide(origin,number,local,device,caller,null,proof,true,true)==REJECT;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,true,true)==ACCEPT;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,false,true)==ASK;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,true,false)==ASK;
        // Same displayed number and alias do not replace either original identity.
        String collision=tag(702,'f');assert QuickProfile.number(collision).equals(device.id);
        QuickProfile swapped=new QuickProfile(device.id,collision,device.name,"windows");
        assert QuickTrust.decide(origin,number,local,device,swapped,proof,proof,true,true)==REJECT;
        assert QuickTrust.decide(origin,number,tag(701,'d'),device,caller,proof,proof,true,true)==REJECT;
        assert QuickTrust.decide(origin,QuickProfile.number(tag(703,'a')),local,device,caller,proof,proof,true,true)==REJECT;
        assert QuickTrust.decide(other,number,local,device,caller,proof,proof,true,true)==REJECT;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof.substring(1),true,true)==REJECT;
        assert QuickTrust.decide(origin,number,local,null,caller,proof,proof,true,true)==REJECT;
        device.alias="Renamed";
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,true,true)==ACCEPT;
        device.saved=false;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,true,true)==REJECT;
        device.saved=true;device.time=0;
        assert QuickTrust.decide(origin,number,local,device,caller,proof,proof,true,true)==REJECT;
        System.out.println("Quick trust · opt-in, migration, full local and peer identity pins, service scope, direction and revocation passed");
    }
}
