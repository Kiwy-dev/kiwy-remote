#pragma once
#include "HostInternal.h"
#include "WinFs.h"
#include "transfer/TransferPath.h"
#include <cstdio>

namespace tv::host_detail {
inline void transferStarted(bool sending){
    if(GetEnvironmentVariableW(L"KIWY_EXCHANGE",nullptr,0)){
        std::puts(sending?"SEND":"RECEIVE");
        std::fflush(stdout);
    }
}
inline std::wstring exchangeLeaf(const std::string& name){
    if(!transfer_path::isValidWindowsSegment(name) || name.front()=='.')return {};
    wchar_t buf[256]{};
    int n=MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,name.data(),int(name.size()),buf,256);
    return std::wstring(buf,n);
}
inline void exchangeRoutes(http::Server& server){
    wchar_t buf[2048]{};
    auto n=GetEnvironmentVariableW(L"KIWY_EXCHANGE",buf,2048);
    std::wstring dir=n && n<2048?buf:L"";
    if(dir.empty() || !fs::isAbsolute(dir) || fs::isRootPath(dir) || fs::canonicalPath(dir)!=dir)return;
    auto valid=[dir]{return !fs::isReparsePoint(dir) && fs::canonicalPath(dir)==dir;};
    server.Get("/api/exchange",[dir,valid](const Req&,Res& res){
        if(!valid())return replyError(res,"Carpeta no disponible",403);
        auto doc=MutJsonDoc::object();
        auto rows=doc.root().addArr("files");
        size_t count=0;
        fs::forEachDirEntry(dir,[&](const fs::DirEntry& e){
            if(!e.isRegularFile() || e.isReparsePoint() || (e.attrs&(FILE_ATTRIBUTE_HIDDEN|FILE_ATTRIBUTE_SYSTEM)))return true;
            char name[1024]{};
            if(!WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,e.name.c_str(),-1,name,sizeof(name),nullptr,nullptr) ||
               exchangeLeaf(name)!=e.name)return true;
            auto h=CreateFileW(e.path.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
            if(h==INVALID_HANDLE_VALUE)return true;
            BY_HANDLE_FILE_INFORMATION info{};
            if(GetFileInformationByHandle(h,&info) && info.nNumberOfLinks==1){
                rows.pushObj().set("name",std::string(name)).set("size",(uint64_t(info.nFileSizeHigh)<<32)|info.nFileSizeLow);
                count++;
            }
            CloseHandle(h);
            return count<2000;
        });
        reply(res,doc);
    });
    server.Get("/api/exchange/file",[dir,valid](const Req& r,Res& res){
        auto name=r.get_param_value("name");
        auto leaf=exchangeLeaf(name);
        if(leaf.empty() || !valid() || !res.file(fs::join(dir,leaf),"application/octet-stream",true))
            return replyError(res,"Archivo no disponible",404);
        std::string encoded;
        for(unsigned char c:name){char hex[4];std::snprintf(hex,sizeof hex,"%%%02X",c);encoded+=hex;}
        res.set_header("Content-Disposition","attachment; filename*=UTF-8''"+encoded);
        res.set_header("X-Content-Type-Options","nosniff");
        transferStarted(true);
    });
    server.Post("/api/exchange/file",[dir,valid](const Req& r,Res& res,const http::ContentReader& read){
        auto leaf=exchangeLeaf(r.get_param_value("name"));
        if(leaf.empty() || !valid())return replyError(res,"Revisa el nombre y la carpeta",400);
        auto h=CreateFileW(fs::join(dir,leaf).c_str(),GENERIC_WRITE|DELETE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
        if(h==INVALID_HANDLE_VALUE)return replyError(res,"Ya existe o no se pudo crear el archivo",409);
        transferStarted(false);
        uint64_t size=0;
        bool ok=read([&](const char* data,size_t len){
            DWORD done=0;
            http::globalTransferPacer().pace(len,res.stopFlag);
            if(len>MAXDWORD || !WriteFile(h,data,DWORD(len),&done,nullptr) || done!=len)return false;
            size+=done;return true;
        });
        if(!ok){
            FILE_DISPOSITION_INFO remove{TRUE};
            SetFileInformationByHandle(h,FileDispositionInfo,&remove,sizeof remove);
        }
        CloseHandle(h);
        if(!ok)return replyError(res,"Transferencia incompleta",500);
        auto doc=MutJsonDoc::object();doc.root().set("size",size);reply(res,doc);
    });
}
}
