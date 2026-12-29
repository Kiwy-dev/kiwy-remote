package dev.kiwy.remote;

import java.util.*;

/** Only approved metadata may reach the file sender. Advance exclusively on "saved". */
final class DirectBatch<T> {
    static final int MAX=50;
    final String id=DirectCode.id();
    private final Map<DirectFile,T> sources;
    private final Map<String,DirectFile> announced=new LinkedHashMap<>();
    private final List<DirectFile> accepted=new ArrayList<>();
    private int saved;

    DirectBatch(Map<DirectFile,T> files){
        if(files.size()<2 || files.size()>MAX)throw new IllegalArgumentException();
        sources=new LinkedHashMap<>(files);
        for(DirectFile item:sources.keySet()){
            if(!item.streaming || id.equals(item.id) || announced.put(item.id,item)!=null)
                throw new IllegalArgumentException();
        }
    }
    Collection<DirectFile> items(){return Collections.unmodifiableCollection(announced.values());}
    void accept(List<String> ids){
        if(!accepted.isEmpty() || ids.isEmpty() || ids.size()>announced.size() ||
                new HashSet<>(ids).size()!=ids.size() || !announced.keySet().containsAll(ids))
            throw new IllegalArgumentException();
        for(String id:ids)accepted.add(announced.get(id));
    }
    int selected(){return accepted.size();}
    int saved(){return saved;}
    DirectFile current(){return accepted.get(saved);}
    T source(){return sources.get(current());}
    boolean markSaved(String itemID){
        if(saved>=accepted.size() || !current().id.equals(itemID))throw new IllegalArgumentException();
        return ++saved==accepted.size();
    }
}
