package dev.kiwy.remote;

import java.io.InterruptedIOException;
import java.util.ArrayList;
import java.util.Collection;
import java.util.List;

/** Move the cursor only after the host has explicitly acknowledged an item. */
final class TransferBatch<T> {
    interface Send<T>{void send(T item,int index,int total)throws Exception;}
    private final List<T> items;
    private volatile int confirmed;
    TransferBatch(Collection<T> files){items=new ArrayList<>(files);}
    int confirmed(){return confirmed;}
    void skipUnconfirmed(){if(confirmed<items.size())items.remove(confirmed);}
    int size(){return items.size();}
    void submit(Send<T> send)throws Exception{
        while(confirmed<items.size()){
            checkCancelled();
            send.send(items.get(confirmed),confirmed+1,items.size());
            confirmed++;
        }
    }
    static void checkCancelled()throws InterruptedIOException{
        if(Thread.currentThread().isInterrupted())throw new InterruptedIOException("Operación cancelada.");
    }
}
