package dev.kiwy.remote;

/**
 * Pure concurrency policy and protocol gating for parallel screen + file sessions.
 * Never infers capability from platform, trust, or truthiness, and never grants
 * file, screen, or remote-control permissions on its own.
 */
final class DirectParallelPolicy {
    enum ScreenOfferAction { ACCEPT_OFFER, SEND_SCREEN_END, END_SESSION, IGNORE }
    enum ScreenAnswerAction { ACCEPT, STOP_SCREEN, END_SESSION, IGNORE }
    enum ScreenEndAction { STOP_SCREEN_NO_ECHO, IGNORE }

    static final class Capabilities {
        private boolean receivedOk,streamingV2,parallelAck,verified;

        void onPeerOk(boolean isStreamingV2,Object parallelV){
            if(receivedOk)return;
            receivedOk=true;
            streamingV2=isStreamingV2;
            parallelAck=isOne(parallelV);
        }

        void onVerified(){verified=true;}

        void reset(){receivedOk=streamingV2=parallelAck=verified=false;}

        boolean parallel(){return verified && streamingV2 && parallelAck;}
    }

    private DirectParallelPolicy(){}

    private static boolean isOne(Object value){
        return value instanceof Integer && ((Integer)value).intValue()==1;
    }

    static boolean capable(boolean verified,boolean streamingV2,Object parallelV){
        return verified && streamingV2 && isOne(parallelV);
    }

    static boolean validScreenId(Object id){
        return id instanceof String && ((String)id).matches("[0-9a-f]{32}");
    }

    static boolean canStartFile(boolean available,boolean parallel,boolean selecting,boolean hasTransfer,
                                boolean hasSharing,boolean hasViewer,boolean mediaRequested,boolean otherShareSession){
        if(!available || selecting || hasTransfer || otherShareSession)return false;
        if(!parallel)return !hasSharing && !hasViewer && !mediaRequested;
        return !mediaRequested;
    }

    static boolean canAcceptIncomingFile(boolean available,boolean active,boolean unlocked,boolean parallel,
                                         boolean selecting,boolean hasTransfer,boolean hasSharing,boolean hasViewer,
                                         boolean mediaRequested,boolean otherShareSession){
        if(!available || !active || !unlocked || selecting || hasTransfer || otherShareSession)return false;
        if(!parallel)return !hasSharing && !hasViewer && !mediaRequested;
        return !mediaRequested;
    }

    static boolean canAcceptPickerResult(int request,int openCode,int saveCode,boolean available,boolean parallel,
                                         boolean selecting,boolean pickerOpen,int pickerRequest,boolean hasTransfer,
                                         boolean selectedMatchesTransfer,boolean fileMode,boolean hasSharing,
                                         boolean hasViewer,boolean otherShareSession){
        if((request!=openCode && request!=saveCode) || !available || !selecting || !pickerOpen ||
           pickerRequest!=request || otherShareSession)return false;
        if(!parallel){
            if(hasSharing)return false;
            if(hasViewer && (request!=openCode || !fileMode))return false;
        }
        if(request==openCode)return !hasTransfer;
        return hasTransfer && selectedMatchesTransfer;
    }

    static boolean shouldKeepViewerOnStop(boolean hasViewer,boolean parallel,boolean pickerOpen,boolean selecting,
                                          int pickerRequest,int openCode,int saveCode,boolean fileMode,
                                          boolean hasTransfer,boolean selectedMatchesTransfer){
        if(!hasViewer || !pickerOpen || !selecting)return false;
        if(pickerRequest==openCode)return fileMode;
        if(pickerRequest==saveCode)return parallel && hasTransfer && selectedMatchesTransfer;
        return false;
    }

    static boolean canStartScreenShare(boolean available,boolean host,boolean parallel,boolean selecting,
                                       boolean hasTransfer,boolean transferAccepted,boolean transferSending,
                                       boolean pinDialogOpen,boolean hasSharing,boolean hasViewer,
                                       boolean mediaRequested,boolean otherShareSession){
        if(!available || !host || hasSharing || hasViewer || mediaRequested || otherShareSession)return false;
        if(selecting || pinDialogOpen)return false;
        if(hasTransfer)return parallel && (transferAccepted || transferSending);
        return true;
    }

    static ScreenOfferAction evaluateScreenOffer(boolean available,boolean host,boolean parallel,
                                                 Object offerId,Object control,boolean validVideoSdp,
                                                 boolean hasSharing,boolean hasViewer,boolean mediaRequested,
                                                 boolean otherShareSession,boolean selecting,boolean pickerOpen,
                                                 boolean pinDialogOpen,boolean hasTransfer,
                                                 boolean transferSending,boolean transferAccepted){
        if(!available)return ScreenOfferAction.IGNORE;
        if(!parallel){
            boolean busy=selecting || hasTransfer || hasSharing || hasViewer || mediaRequested ||
                otherShareSession || pickerOpen || pinDialogOpen;
            if(host || busy || !(control instanceof Boolean) || !validVideoSdp)return ScreenOfferAction.END_SESSION;
            return ScreenOfferAction.ACCEPT_OFFER;
        }
        if(host || !validScreenId(offerId))return ScreenOfferAction.IGNORE;
        if(!(control instanceof Boolean) || !validVideoSdp)return ScreenOfferAction.SEND_SCREEN_END;
        if(hasSharing || hasViewer || mediaRequested || otherShareSession)return ScreenOfferAction.SEND_SCREEN_END;
        if(selecting || pickerOpen || pinDialogOpen)return ScreenOfferAction.SEND_SCREEN_END;
        if(hasTransfer && !transferSending && !transferAccepted)return ScreenOfferAction.SEND_SCREEN_END;
        return ScreenOfferAction.ACCEPT_OFFER;
    }

    static ScreenAnswerAction evaluateScreenAnswer(boolean available,boolean host,boolean parallel,
                                                   boolean hasSharing,boolean offerSent,boolean alreadyAnswered,
                                                   String activeScreenId,Object answerId,boolean validVideoSdp){
        if(!available)return ScreenAnswerAction.IGNORE;
        if(!parallel){
            if(host && hasSharing && !alreadyAnswered && validVideoSdp)return ScreenAnswerAction.ACCEPT;
            return ScreenAnswerAction.END_SESSION;
        }
        if(!host || !hasSharing || !offerSent || activeScreenId==null)return ScreenAnswerAction.IGNORE;
        if(!validScreenId(answerId) || !activeScreenId.equals(answerId))return ScreenAnswerAction.IGNORE;
        if(alreadyAnswered || !validVideoSdp)return ScreenAnswerAction.STOP_SCREEN;
        return ScreenAnswerAction.ACCEPT;
    }

    static ScreenEndAction evaluateScreenEnd(boolean available,boolean parallel,String activeScreenId,Object endId){
        if(!available || !parallel || activeScreenId==null)return ScreenEndAction.IGNORE;
        if(!validScreenId(endId) || !activeScreenId.equals(endId))return ScreenEndAction.IGNORE;
        return ScreenEndAction.STOP_SCREEN_NO_ECHO;
    }

    static boolean shouldSendScreenEndOnStop(boolean available,boolean parallel,boolean offerSent,
                                             boolean remoteEnded,String activeScreenId){
        return available && parallel && offerSent && !remoteEnded && validScreenId(activeScreenId);
    }

    static boolean canRequestPin(boolean requestMatchesTransfer,boolean active,boolean available,
                                 boolean macFileGate,String destination,boolean pinDialogOpen,
                                 boolean finishing,boolean parallel,boolean hasViewer,boolean fileMode){
        return requestMatchesTransfer && active && available && macFileGate && destination!=null
            && !pinDialogOpen && !finishing && (parallel || !hasViewer || fileMode);
    }

    static boolean shouldBlockHostGesturesForFile(boolean selecting,boolean pickerOpen,boolean pinDialogOpen,
                                                  boolean hasTransfer,boolean transferSending,boolean transferAccepted){
        return selecting || pickerOpen || pinDialogOpen || (hasTransfer && !transferSending && !transferAccepted);
    }

    static boolean shouldPauseOnPinLoss(boolean pinDialogOpen,boolean hasTransfer,boolean transferSending){
        return pinDialogOpen && hasTransfer && transferSending;
    }

    static boolean canPump(boolean closed,boolean sending,boolean accepted,boolean hasFile){
        return !closed && sending && accepted && hasFile;
    }

    static boolean matchesPendingScreenOffer(boolean available,boolean parallel,boolean mediaRequested,
                                             boolean hasViewer,String activeOfferId,String buttonOfferId){
        if(!available || !mediaRequested || hasViewer)return false;
        if(parallel)return validScreenId(activeOfferId) && activeOfferId.equals(buttonOfferId);
        return activeOfferId==null && buttonOfferId==null;
    }

    static boolean shouldRestoreActivityViewsOnStopViewer(boolean finishing,boolean activityFinishing,boolean activityDestroyed){
        return !finishing && !activityFinishing && !activityDestroyed;
    }

    static boolean shouldKeepShareSessionOnFinish(boolean isDirect,boolean directParallel,boolean sharing,boolean explicitStop){
        return isDirect && directParallel && sharing && !explicitStop;
    }
}
