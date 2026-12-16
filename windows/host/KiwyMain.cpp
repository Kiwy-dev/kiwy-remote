#include "Host.h"
#include "KiwyPair.h"
#include <windows.h>
#include <roapi.h>
#include <cstdio>
#include <thread>
#include <memory>

int main() {
    // The parent sends two stable node IDs on a private pipe. EOF ends sharing.
    char a[128]{},b[128]{};
    if(!fgets(a,sizeof a,stdin) || !fgets(b,sizeof b,stdin)) return 2;
    tv::KiwyPair pair{a,b};
    for(auto* s:{&pair.self,&pair.peer}){
        s->resize(s->find_first_of("\r\n") == std::string::npos ? s->size() : s->find_first_of("\r\n"));
        if(s->empty() || s->find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")!=std::string::npos) return 2;
    }
    if(!pair.accepts(pair.self,pair.peer)) return 2;
    auto quit=std::make_shared<std::atomic_bool>(false);
    std::thread([quit]{std::getchar();quit->store(true);}).detach();
    if(FAILED(RoInitialize(RO_INIT_MULTITHREADED))) return 3;
    bool ok=tv::serve(false,*quit,nullptr,nullptr,nullptr,nullptr,&pair);
    RoUninitialize();
    return ok?0:1;
}
