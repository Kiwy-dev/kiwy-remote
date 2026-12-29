#include "../host/KiwyPair.h"
#include "../host/transfer/Transfer.h"
#include <string>

// Real Win32 creates, collision handling and cleanup, always under a new fixture.
// No user Downloads or clipboard payloads are read or written.
int main() {
    wchar_t root[MAX_PATH]{}, temp[MAX_PATH]{};
    if (!GetTempPathW(MAX_PATH,root) || !GetTempFileNameW(root,L"kwi",0,temp)) return 1;
    if (!DeleteFileW(temp) || !CreateDirectoryW(temp,nullptr)) return 2;
    tv::KiwyPair pair{"desktop",{},{}};
    const auto now=std::time(nullptr);
    for(const std::string peer : {"Mac","mac"})
        if(!pair.add(peer+" - "+std::to_string(now+600),now))return 3;
    tv::Transfer transfer(temp,&pair);
    tv::Transfer::UploadFile invalid;
    invalid.inboxPeer="../bad";
    if(transfer.createUploadFile("bad.txt","downloads",invalid))return 4;
    tv::Transfer::UploadFile first,second,other;
    first.inboxPeer=second.inboxPeer="Mac";
    other.inboxPeer="mac";
    for(auto out : {&first,&second,&other}){
        if(!transfer.createUploadFile("note.txt","downloads",*out))return 5;
        if(!CloseHandle(out->handle))return 6;
    }
    if(first.path==second.path || first.relativePath!="Kiwy Remote/Equipo-~Mac/note.txt" ||
       other.relativePath!="Kiwy Remote/Equipo-mac/note.txt")return 7;
    for(auto out : {&first,&second,&other})if(!DeleteFileW(out->path.c_str()))return 8;
    const std::wstring inbox=std::wstring(temp)+L"\\Kiwy Remote";
    if(!RemoveDirectoryW((inbox+L"\\Equipo-~Mac").c_str()) || !RemoveDirectoryW((inbox+L"\\Equipo-mac").c_str()) ||
       !RemoveDirectoryW(inbox.c_str()) || !RemoveDirectoryW(temp))return 9;
    return 0;
}
