package dev.kiwy.remote;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import java.io.*;
import java.util.*;
import java.util.zip.*;

final class FolderZip {
    private final Uri tree;
    private final ContentResolver resolver;
    private final HashSet<String> visited=new HashSet<>();
    private final byte[] block=new byte[65536];
    private int count;
    FolderZip(ContentResolver source,Uri folder){resolver=source;tree=folder;}
    void create(File dest)throws IOException{
        try(ZipOutputStream out=new ZipOutputStream(new BufferedOutputStream(new FileOutputStream(dest)))){
            write(out,DocumentsContract.getTreeDocumentId(tree),"",0);
        }
    }
    private void write(ZipOutputStream out,String parent,String prefix,int depth)throws IOException{
        if(depth>48 || !visited.add(parent))throw new IOException("Carpeta demasiado profunda o repetida.");
        Uri children=DocumentsContract.buildChildDocumentsUriUsingTree(tree,parent);
        String[] projection={Document.COLUMN_DOCUMENT_ID,Document.COLUMN_DISPLAY_NAME,Document.COLUMN_MIME_TYPE};
        try(Cursor rows=resolver.query(children,projection,null,null,null)){
            if(rows==null)throw new IOException("No se pudo leer la carpeta.");
            while(rows.moveToNext()){
                TransferBatch.checkCancelled();
                if(++count>20000)throw new IOException("Selecciona una carpeta con menos archivos.");
                String id=rows.getString(0),name=rows.getString(1);
                if(name==null || name.isEmpty() || name.equals(".") || name.equals("..") ||
                   name.matches("(?s).*[\\p{Cc}\\p{Cf}/\\\\].*"))throw new IOException("Hay un nombre de archivo incompatible.");
                boolean directory=Document.MIME_TYPE_DIR.equals(rows.getString(2));
                String path=prefix+name+(directory?"/":"");
                out.putNextEntry(new ZipEntry(path));
                if(!directory){
                    try(InputStream input=resolver.openInputStream(DocumentsContract.buildDocumentUriUsingTree(tree,id))){
                        if(input==null)throw new IOException("No se pudo abrir un archivo.");
                        int n;
                        while((n=input.read(block))!=-1){TransferBatch.checkCancelled();out.write(block,0,n);}
                    }
                }
                out.closeEntry();
                if(directory)write(out,id,path,depth+1);
            }
        }
    }
}
