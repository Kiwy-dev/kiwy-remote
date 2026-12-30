import SwiftUI

/// Help for the Mac viewer of an Android screen. This never changes control permissions.
struct AndroidGestureGuide:View {
    let media:KiwyPairMedia
    let control:Bool
    private final class Options:ObservableObject {
        @Published var showing=false
        @Published var metrics:String?
    }
    @StateObject private var options=Options()

    var body:some View {
        Button {options.showing=true} label:{
            Label("Guía de gestos",systemImage:"hand.tap")
        }
        .fixedSize()
        .accessibilityLabel("Guía de gestos para Android")
        .help("Cómo usar el mouse y el trackpad en Android")
        .popover(isPresented:$options.showing) {
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    SectionCaption("Gestos para Android")
                    Spacer()
                    Button("Cerrar"){options.showing=false}
                }
                Guidance(text:control
                    ? "Abre la app que quieras usar en el teléfono. En la Mac, pulsa «Controlar pantalla»."
                    : "Solo imagen. Para usar estos gestos, elige «Ver y controlar» al compartir desde Android.")
                Divider()
                gesture("hand.tap","Tocar","Haz clic sobre la imagen del teléfono.")
                gesture("hand.point.up.left","Mantener pulsado","Mantén el clic un segundo y suelta.")
                gesture("arrow.left.and.right","Deslizar","Haz clic y arrastra. Al soltar, Android traza una línea recta entre los dos puntos.")
                gesture("computermouse","Desplazar contenido","Pon el puntero sobre la lista y usa la rueda o desliza dos dedos en el trackpad.")
                Divider()
                Guidance(text:"Evita los bordes. Kiwy, los ajustes del sistema y los permisos se manejan desde el teléfono.")
                if let metrics=options.metrics {
                    Text(metrics).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(18).frame(width:360)
            .task {
                options.metrics=nil
                while !Task.isCancelled {
                    let current=await media.viewerMetrics()
                    guard !Task.isCancelled else{return}
                    options.metrics=current
                    try? await Task.sleep(nanoseconds:2_000_000_000)
                }
            }
        }
    }

    private func gesture(_ symbol:String,_ title:String,_ detail:String)->some View {
        HStack(alignment:.top,spacing:10) {
            Image(systemName:symbol).font(.title3).foregroundStyle(KiwyStyle.tint)
                .frame(width:24,height:22).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text(title).font(.headline)
                Guidance(text:detail)
            }
        }.accessibilityElement(children:.combine)
    }
}
