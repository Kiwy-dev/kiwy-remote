#include "Host.h"
#include "KiwyPair.h"
#include <windows.h>
#include <roapi.h>
#include <cstdio>
#include <thread>
#include <memory>

int main() {
    // A blank line ends the allowlist. EOF on the private pipe stops the host.
    auto readLine=[](std::string& out) {
        char line[192]{};
        if (!fgets(line,sizeof line,stdin)) return false;
        out=line;
        if(!out.ends_with('\n')) return false;
        out.resize(out.find_first_of("\r\n"));
        return true;
    };
    tv::KiwyPair pair;
    if(!readLine(pair.self) || !readLine(pair.windowsCertificate)) return 2;
    if(pair.windowsCertificate!="-" && (pair.windowsCertificate.size()!=64 ||
       pair.windowsCertificate.find_first_not_of("0123456789ABCDEF")!=std::string::npos)) return 2;
    for (;;) {
        std::string line;
        if(!readLine(line)) return 2;
        if(line.empty()) break;
        if(!pair.add(line,std::time(nullptr))) return 2;
    }
    if(pair.grants.empty()) return 2;
    auto quit=std::make_shared<std::atomic_bool>(false);
    std::thread([quit]{std::getchar();quit->store(true);}).detach();
    if(FAILED(RoInitialize(RO_INIT_MULTITHREADED))) return 3;
    bool ok=tv::serve(false,*quit,nullptr,nullptr,nullptr,nullptr,&pair);
    RoUninitialize();
    return ok?0:1;
}
