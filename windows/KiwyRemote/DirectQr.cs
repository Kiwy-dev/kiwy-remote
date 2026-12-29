using System.IO;
using ZXing;
using ZXing.Common;

namespace KiwyRemote;

// Decode only QR text from bounded BGRA buffers. The data peer still verifies
// expiry, the reply's SHA-256 binding and the complete SDP before use.
internal static class DirectQr
{
    internal static int BufferSize(int width,int height){
        if(width is <21 or >4096 || height is <21 or >4096 || width*height>8388608)
            throw new InvalidDataException();
        return width*height*4;
    }

    internal static string Decode(byte[] pixels,int width,int height){
        if(pixels.Length!=BufferSize(width,height))throw new InvalidDataException();
        var reader=new BarcodeReaderGeneric{
            Options=new DecodingOptions{TryHarder=true,PossibleFormats=[BarcodeFormat.QR_CODE]}
        };
        var matches=reader.DecodeMultiple(pixels,width,height,RGBLuminanceSource.BitmapFormat.BGRA32);
        if(matches is not {Length:1})throw new InvalidDataException();
        string code=matches[0].Text.Trim();
        if(code.Length>24576 || !(code.StartsWith("K1O.",StringComparison.Ordinal) ||
           code.StartsWith("K1A.",StringComparison.Ordinal)) ||
           !code.All(c=>char.IsAsciiLetterOrDigit(c) || c is '.' or '_' or '-'))
            throw new InvalidDataException();
        return code;
    }
}
