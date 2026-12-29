#include "../host/KiwyPair.h"
#ifdef _WIN32
#include "../host/KiwyStore.h"
#endif
int main(){
    tv::KiwyPair pair{"desktop",{}, {}};
    if (tv::KiwyPair::inboxName("Mac_a1-Z")!="Equipo-~Mac_a1-~Z" ||
        tv::KiwyPair::inboxName("mac")=="Equipo-~Mac" ||
        !tv::KiwyPair::inboxName("../bad").empty() || !tv::KiwyPair::inboxName("").empty() ||
        !tv::KiwyPair::inboxName("~Mac").empty())return 14;
    const int64_t now=std::time(nullptr);
    auto expires=" "+std::to_string(now+800);
    if(!pair.add("phone 12345678123456781234567812345678"+expires,now) ||
       !pair.add("mac -"+expires,now)) return 1;
    if(!pair.accepts("desktop","phone") || !pair.accepts("desktop","mac") ||
       pair.accepts("desktop","other") || pair.accepts("other","phone")) return 2;
    if(pair.lookup("desktop","phone",now+800) || pair.lookup("desktop","mac")->persistent()) return 3;
    if(!pair.add("laptop files"+expires,now) || !pair.lookup("desktop","laptop")->filesOnly() ||
       pair.lookup("desktop","laptop")->persistent() || pair.lookup("desktop","mac")->filesOnly())return 15;
    for(auto bad:{"desktop -","phone -","other 12345678123456781234567812345678","p ../bad","bad id -","missing"})
        if(pair.add(bad+expires,now)) return 4;
    struct TestPeer {std::string id;};
    std::vector<TestPeer> peers{{"mac"},{"other"},{"phone"}};
    pair.grants[0].until=now+20;
    if(!pair.canShare("desktop",peers,now+20) || pair.lookup("desktop","phone",now+20) ||
       !pair.lookup("desktop","mac",now+20))return 11;
    if(pair.canShare("other",peers,now) || pair.canShare("desktop",peers,now+800))return 12;
    peers.erase(peers.begin());
    if(pair.canShare("desktop",peers,now+20))return 13;
    if(pair.add("expired - 1",now) || pair.add("forever - 9999999999",now)) return 5;
#ifdef _WIN32
    // Use an isolated scratch profile for the encrypted round trip.
    wchar_t dir[MAX_PATH]{},temp[MAX_PATH]{};
    if(!GetTempPathW(MAX_PATH,dir) || !GetTempFileNameW(dir,L"kwy",0,temp))return 6;
    if(!DeleteFileW(temp) || !CreateDirectoryW(temp,nullptr) || !SetEnvironmentVariableW(L"LOCALAPPDATA",temp))return 7;
    std::wstring store=std::wstring(temp)+L"\\KiwyRemote";
    if(!CreateDirectoryW(store.c_str(),nullptr))return 8;
    auto key=pair.grants.front().generation;
    if(!tv::KiwyStore::write(key,"fixture") || tv::KiwyStore::read(key)!="fixture" ||
        !tv::KiwyStore::read("../bad").empty())return 9;
    if(!DeleteFileW(tv::KiwyStore::path(key).c_str()) || !RemoveDirectoryW(store.c_str()) || !RemoveDirectoryW(temp))return 10;
#endif
    return 0;
}
