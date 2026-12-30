package dev.kiwy.remote;

final class DirectParallelPolicyTest {
    public static void main(String[] args){
        String id1=DirectCode.id();
        String id2=DirectCode.id();
        assert !id1.equals(id2);
        assert DirectParallelPolicy.validScreenId(id1);
        assert !DirectParallelPolicy.validScreenId(null);
        assert !DirectParallelPolicy.validScreenId(id1.toUpperCase());
        assert !DirectParallelPolicy.validScreenId(id1.substring(0,31));
        assert !DirectParallelPolicy.validScreenId(id1+"0");
        assert !DirectParallelPolicy.validScreenId("01234567-89ab-cdef-0123-456789abcdef");

        // 1. Negotiation: verified + streaming v2 + integer 1 in first ok only.
        assert DirectParallelPolicy.capable(true,true,Integer.valueOf(1));
        assert !DirectParallelPolicy.capable(false,true,Integer.valueOf(1));
        assert !DirectParallelPolicy.capable(true,false,Integer.valueOf(1));
        assert !DirectParallelPolicy.capable(true,true,null);
        assert !DirectParallelPolicy.capable(true,true,"1");
        assert !DirectParallelPolicy.capable(true,true,Boolean.TRUE);
        assert !DirectParallelPolicy.capable(true,true,Long.valueOf(1));
        assert !DirectParallelPolicy.capable(true,true,Integer.valueOf(2));
        assert !DirectParallelPolicy.capable(true,true,Integer.valueOf(0));

        DirectParallelPolicy.Capabilities caps=new DirectParallelPolicy.Capabilities();
        assert !caps.parallel();
        caps.onPeerOk(true,Integer.valueOf(1));
        assert !caps.parallel(); // never active before verified
        caps.onPeerOk(false,Integer.valueOf(0)); // second ok ignored
        caps.onVerified();
        assert caps.parallel();
        caps.reset();
        assert !caps.parallel();
        caps.onPeerOk(true,"1"); // truthiness rejected
        caps.onPeerOk(true,Integer.valueOf(1)); // second ok cannot upgrade
        caps.onVerified();
        assert !caps.parallel();

        // 2. Legacy compatibility (parallel=false): file and media remain mutually exclusive.
        assert DirectParallelPolicy.canStartFile(true,false,false,false,false,false,false,false);
        assert !DirectParallelPolicy.canStartFile(true,false,false,false,true,false,false,false);
        assert !DirectParallelPolicy.canStartFile(true,false,false,false,false,true,false,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,true,false,false,false,true,false,false,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,true,false,false,false,false,true,false,false);
        assert !DirectParallelPolicy.canStartScreenShare(true,true,false,false,true,true,true,false,false,false,false,false);
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,false,null,Boolean.TRUE,true,false,false,false,false,false,false,false,true,true,true)
            ==DirectParallelPolicy.ScreenOfferAction.END_SESSION;
        assert DirectParallelPolicy.evaluateScreenAnswer(
            true,true,false,true,true,false,null,null,true)
            ==DirectParallelPolicy.ScreenAnswerAction.ACCEPT;
        assert DirectParallelPolicy.evaluateScreenAnswer(
            true,true,false,true,true,false,null,null,false)
            ==DirectParallelPolicy.ScreenAnswerAction.END_SESSION;
        assert !DirectParallelPolicy.shouldSendScreenEndOnStop(true,false,true,false,id1);

        // 3. Parallel mode (parallel=true): screen -> file and file -> screen in both directions.
        // Screen first (viewer or host), then send/receive file:
        assert DirectParallelPolicy.canStartFile(true,true,false,false,true,false,false,false);
        assert DirectParallelPolicy.canStartFile(true,true,false,false,false,true,false,false);
        assert DirectParallelPolicy.canAcceptIncomingFile(true,true,true,true,false,false,true,false,false,false);
        assert DirectParallelPolicy.canAcceptIncomingFile(true,true,true,true,false,false,false,true,false,false);
        // Never accept incoming file while backgrounded, locked, pending screen offer, or other ShareSession:
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,false,true,true,false,false,true,false,false,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,false,true,false,false,true,false,false,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,true,true,false,false,false,true,true,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,true,true,false,false,false,false,false,true);
        // Single active transfer on Android (no two concurrent transfers):
        assert !DirectParallelPolicy.canStartFile(true,true,false,true,false,true,false,false);
        assert !DirectParallelPolicy.canAcceptIncomingFile(true,true,true,true,false,true,false,true,false,false);

        // File first (accepted inbound or outbound without sensitive dialog), then screen:
        assert DirectParallelPolicy.canStartScreenShare(true,true,true,false,true,true,false,false,false,false,false,false);
        assert DirectParallelPolicy.canStartScreenShare(true,true,true,false,true,false,true,false,false,false,false,false);
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,false,true,false,true)
            ==DirectParallelPolicy.ScreenOfferAction.ACCEPT_OFFER;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,false,true,true,false)
            ==DirectParallelPolicy.ScreenOfferAction.ACCEPT_OFFER;

        // Pending inbound file offer vs accepted transfer, and sensitive local panels:
        assert !DirectParallelPolicy.canStartScreenShare(true,true,true,false,true,false,false,false,false,false,false,false);
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,false,true,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,true,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,true,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,true,true,true,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(true,false,false,false,false,false);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,true,false,false,false,false);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,true,true,true,false);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,false,true,false,false);
        assert !DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,false,true,false,true);
        assert !DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,false,true,true,false);

        // 4. Invalid/unverified offers never grant anything; stale/other-id signals ignored; no echo on screenEnd.
        assert DirectParallelPolicy.evaluateScreenOffer(
            false,false,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,true,true,id1,Boolean.TRUE,true,false,false,false,false,false,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,"bad-id",Boolean.TRUE,true,false,false,false,false,false,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,"true",true,false,false,false,false,false,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;
        assert DirectParallelPolicy.evaluateScreenOffer(
            true,false,true,id1,Boolean.TRUE,false,false,false,false,false,false,false,false,false,false,false)
            ==DirectParallelPolicy.ScreenOfferAction.SEND_SCREEN_END;

        assert DirectParallelPolicy.evaluateScreenAnswer(true,true,true,true,true,false,id1,id1,true)
            ==DirectParallelPolicy.ScreenAnswerAction.ACCEPT;
        assert DirectParallelPolicy.evaluateScreenAnswer(true,true,true,true,true,false,id1,id2,true)
            ==DirectParallelPolicy.ScreenAnswerAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenAnswer(true,true,true,true,true,false,id1,null,true)
            ==DirectParallelPolicy.ScreenAnswerAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenAnswer(true,true,true,true,true,true,id1,id1,true)
            ==DirectParallelPolicy.ScreenAnswerAction.STOP_SCREEN;
        assert DirectParallelPolicy.evaluateScreenAnswer(true,true,true,true,true,false,id1,id1,false)
            ==DirectParallelPolicy.ScreenAnswerAction.STOP_SCREEN;

        assert DirectParallelPolicy.evaluateScreenEnd(true,true,id1,id1)
            ==DirectParallelPolicy.ScreenEndAction.STOP_SCREEN_NO_ECHO;
        assert DirectParallelPolicy.evaluateScreenEnd(true,true,id1,id2)
            ==DirectParallelPolicy.ScreenEndAction.IGNORE;
        assert DirectParallelPolicy.evaluateScreenEnd(true,false,id1,id1)
            ==DirectParallelPolicy.ScreenEndAction.IGNORE;
        assert DirectParallelPolicy.shouldSendScreenEndOnStop(true,true,true,false,id1);
        assert !DirectParallelPolicy.shouldSendScreenEndOnStop(true,true,true,true,id1); // no echo
        assert !DirectParallelPolicy.shouldSendScreenEndOnStop(true,true,false,false,id1); // offer never sent

        // 5. Picker results, onStop retention (OPEN and valid SAVE), and PIN requests with active video.
        final int OPEN=41,SAVE=42;
        assert DirectParallelPolicy.canAcceptPickerResult(OPEN,OPEN,SAVE,true,true,true,true,OPEN,false,false,true,false,true,false);
        assert DirectParallelPolicy.canAcceptPickerResult(SAVE,OPEN,SAVE,true,true,true,true,SAVE,true,true,false,false,true,false);
        assert DirectParallelPolicy.canAcceptPickerResult(OPEN,OPEN,SAVE,true,true,true,true,OPEN,false,false,false,true,false,false);
        assert !DirectParallelPolicy.canAcceptPickerResult(SAVE,OPEN,SAVE,true,false,true,true,SAVE,true,true,false,false,true,false);
        assert !DirectParallelPolicy.canAcceptPickerResult(OPEN,OPEN,SAVE,true,true,true,true,OPEN,false,false,true,false,true,true);

        assert DirectParallelPolicy.shouldKeepViewerOnStop(true,true,true,true,OPEN,OPEN,SAVE,true,false,false);
        assert DirectParallelPolicy.shouldKeepViewerOnStop(true,true,true,true,SAVE,OPEN,SAVE,false,true,true);
        assert !DirectParallelPolicy.shouldKeepViewerOnStop(true,false,true,true,SAVE,OPEN,SAVE,false,true,true);
        assert !DirectParallelPolicy.shouldKeepViewerOnStop(true,true,true,true,SAVE,OPEN,SAVE,false,true,false);
        assert !DirectParallelPolicy.shouldKeepViewerOnStop(true,true,false,true,SAVE,OPEN,SAVE,false,true,true);

        assert DirectParallelPolicy.canRequestPin(true,true,true,true,"Mac",false,false,true,true,false);
        assert !DirectParallelPolicy.canRequestPin(true,true,true,true,"Mac",false,false,false,true,false);
        assert DirectParallelPolicy.canRequestPin(true,true,true,true,"Mac",false,false,false,true,true);
        assert !DirectParallelPolicy.canRequestPin(true,false,true,true,"Mac",false,false,true,true,false);
        assert DirectParallelPolicy.shouldPauseOnPinLoss(true,true,true);
        assert !DirectParallelPolicy.shouldPauseOnPinLoss(false,true,true);
        assert !DirectParallelPolicy.shouldPauseOnPinLoss(true,true,false);

        // 6. Revision 2 checks: pumpMore/pump guard, SAVE async acceptance gate, pending offer ID matching,
        // stopViewer/screenEnd view restoration even with picker open, and ShareActivity finish retention.
        assert DirectParallelPolicy.canPump(false,true,true,true);
        assert !DirectParallelPolicy.canPump(true,true,true,true);   // closed
        assert !DirectParallelPolicy.canPump(false,false,true,true);  // not sending
        assert !DirectParallelPolicy.canPump(false,true,false,true);  // next batch item before accept
        assert !DirectParallelPolicy.canPump(false,true,true,false);  // no active file

        // SAVE before accepted=true: host gestures remain blocked and host share button stays hidden;
        // only once accepted=true (with picker/PIN closed) are gestures unblocked and share enabled.
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,false,true,false,false);
        assert !DirectParallelPolicy.canStartScreenShare(true,true,true,false,true,false,false,false,false,false,false,false);
        assert !DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,false,true,false,true);
        assert DirectParallelPolicy.canStartScreenShare(true,true,true,false,true,true,false,false,false,false,false,false);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(true,false,false,true,false,true);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,true,false,true,false,true);
        assert DirectParallelPolicy.shouldBlockHostGesturesForFile(false,false,true,true,false,true);

        // Pending screen offer button ID must match active offer ID (no stale/obsolete offer actions).
        assert DirectParallelPolicy.matchesPendingScreenOffer(true,true,true,false,id1,id1);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,true,true,false,id1,id2);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,true,true,false,id1,null);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,true,true,false,"bad",id1);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,true,false,false,id1,id1);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,true,true,true,id1,id1);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(false,true,true,false,id1,id1);
        assert DirectParallelPolicy.matchesPendingScreenOffer(true,false,true,false,null,null);
        assert !DirectParallelPolicy.matchesPendingScreenOffer(true,false,true,false,null,id1);

        // Restore activity views after stopViewer / screenEnd regardless of picker state unless finishing/destroyed.
        assert DirectParallelPolicy.shouldRestoreActivityViewsOnStopViewer(false,false,false);
        assert !DirectParallelPolicy.shouldRestoreActivityViewsOnStopViewer(true,false,false);
        assert !DirectParallelPolicy.shouldRestoreActivityViewsOnStopViewer(false,true,false);
        assert !DirectParallelPolicy.shouldRestoreActivityViewsOnStopViewer(false,false,true);

        // Host ShareActivity over DirectActivity keeps ShareSession alive when returning to files unless explicit stop.
        assert DirectParallelPolicy.shouldKeepShareSessionOnFinish(true,true,true,false);
        assert !DirectParallelPolicy.shouldKeepShareSessionOnFinish(true,true,true,true);
        assert !DirectParallelPolicy.shouldKeepShareSessionOnFinish(true,true,false,false);
        assert !DirectParallelPolicy.shouldKeepShareSessionOnFinish(true,false,true,false);
        assert !DirectParallelPolicy.shouldKeepShareSessionOnFinish(false,true,true,false);

        System.out.println("Direct parallel policy matrix, negotiation, ordering, isolation, picker and PIN checks passed");
    }
}
