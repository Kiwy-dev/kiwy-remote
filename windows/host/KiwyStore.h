#pragma once
#include <windows.h>
#include <wincrypt.h>
#include <string>
#include <vector>

namespace tv {
// Current-user DPAPI only. A renewed grant always gets a fresh random generation.
struct KiwyStore {
    static std::wstring path(const std::string& generation) {
        if (generation.size()!=32 || generation.find_first_not_of("0123456789abcdefABCDEF")!=std::string::npos) return {};
        wchar_t base[4096]{};
        DWORD n=GetEnvironmentVariableW(L"LOCALAPPDATA",base,4096);
        if (!n || n>=4096) return {};
        return std::wstring(base)+L"\\KiwyRemote\\session-"+std::wstring(generation.begin(),generation.end())+L".bin";
    }
    static std::string read(const std::string& generation) {
        auto file=path(generation);
        if(file.empty()) return {};
        HANDLE h=CreateFileW(file.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
        if(h==INVALID_HANDLE_VALUE) return {};
        BYTE buf[8192]; DWORD size=0;
        BOOL ok=ReadFile(h,buf,sizeof buf,&size,nullptr);
        CloseHandle(h);
        if(!ok || !size || size>=sizeof buf) return {};
        DATA_BLOB cipher{size,buf},plain{};
        if(!CryptUnprotectData(&cipher,nullptr,nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&plain)) return {};
        std::string data(reinterpret_cast<char*>(plain.pbData),plain.cbData);
        SecureZeroMemory(plain.pbData,plain.cbData);
        LocalFree(plain.pbData);
        return data;
    }
    static bool write(const std::string& generation, std::string data) {
        auto file=path(generation);
        if(file.empty() || data.size()>4096) return false;
        DATA_BLOB plain{static_cast<DWORD>(data.size()),reinterpret_cast<BYTE*>(data.data())},cipher{};
        BOOL ok=CryptProtectData(&plain,L"Kiwy Remote",nullptr,nullptr,nullptr,CRYPTPROTECT_UI_FORBIDDEN,&cipher);
        SecureZeroMemory(plain.pbData,plain.cbData);
        if(!ok) return false;
        auto tmp=file+L".tmp";
        HANDLE h=CreateFileW(tmp.c_str(),GENERIC_WRITE,0,nullptr,CREATE_ALWAYS,FILE_ATTRIBUTE_NORMAL,nullptr);
        DWORD written=0;
        ok=h!=INVALID_HANDLE_VALUE && WriteFile(h,cipher.pbData,cipher.cbData,&written,nullptr) && written==cipher.cbData;
        if(h!=INVALID_HANDLE_VALUE) CloseHandle(h);
        LocalFree(cipher.pbData);
        if(ok && MoveFileExW(tmp.c_str(),file.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH)) return true;
        DeleteFileW(tmp.c_str());
        return false;
    }
};
}
