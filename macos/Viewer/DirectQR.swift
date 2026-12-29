import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import Vision

/// Manual, one-shot exchange. Reading an image never follows a URL or contacts a server.
enum DirectQR {
    private static let context=CIContext()
    static func image(_ code:String) -> NSImage? {
        guard !code.isEmpty,code.utf8.count<=2940 else{return nil}
        let qr=CIFilter.qrCodeGenerator()
        qr.message=Data(code.utf8)
        qr.correctionLevel="L"
        guard let matrix=qr.outputImage else{return nil}
        let region=matrix.extent.insetBy(dx:-4,dy:-4)
        let quiet=CIImage(color:.white).cropped(to:region)
        let output=matrix.composited(over:quiet).transformed(by:CGAffineTransform(scaleX:7,y:7))
        guard let cg=context.createCGImage(output,from:output.extent) else{return nil}
        return NSImage(cgImage:cg,size:NSSize(width:output.extent.width,height:output.extent.height))
    }

    static func read(_ imageData:Data) throws -> String {
        let issue=AlertMessage("No pude leer un solo QR de Kiwy. Usa la imagen original o pega el código completo.")
        guard imageData.count<=16*1024*1024,
              let source=CGImageSourceCreateWithData(imageData as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:2400
              ] as CFDictionary) else{throw issue}
        let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:[CIDetectorAccuracy:CIDetectorAccuracyHigh])
        let codes=detector?.features(in:CIImage(cgImage:image)).compactMap {($0 as? CIQRCodeFeature)?.messageString} ?? []
        if codes.count==1,let value=codes.first{return value}
        guard codes.isEmpty else{throw issue}
        let request=VNDetectBarcodesRequest()
        request.symbologies=[.qr]
        try VNImageRequestHandler(cgImage:image).perform([request])
        guard let results=request.results,results.count==1,let value=results.first?.payloadStringValue else{throw issue}
        return value
    }
}
