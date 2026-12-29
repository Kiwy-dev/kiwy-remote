import SwiftUI

enum KiwyStyle {
    private static func adaptive(_ day:Int,_ night:Int)->Color {
        Color(nsColor:NSColor(name:nil){theme in
            let hex=theme.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? night:day
            return NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,
                           blue:CGFloat(hex&255)/255,alpha:1)
        })
    }
    static let ink=adaptive(0x101114,0x16181C)
    static let surface=adaptive(0xFFFFFF,0x0B0C0E)
    static let sidebar=adaptive(0xF5F5F6,0x151619)
    static let panel=adaptive(0xFFFFFF,0x17181B)
    static let tint=adaptive(0x111214,0x66FF00)
    static let onTint=adaptive(0xFFFFFF,0x090B08)
    static let onDark=adaptive(0xFFFFFF,0x66FF00)
    static let mark:NSImage = {
        let symbol=Bundle.main.url(forResource:"kiwy-mark",withExtension:"png").flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName:"desktopcomputer",accessibilityDescription:nil)!
        symbol.isTemplate=true
        return symbol
    }()
}

struct PageHeading:View {
    let title:String
    let detail:String
    init(_ title:String,_ detail:String){self.title=title;self.detail=detail}
    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.system(size:26,weight:.bold,design:.rounded)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size:14)).foregroundStyle(.primary.opacity(0.76)).fixedSize(horizontal:false,vertical:true)
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.bottom,4)
    }
}

struct RoleIcon:View {
    let symbol:String
    var color:Color=KiwyStyle.tint
    var body:some View {
        Image(systemName:symbol)
            .font(.system(size:19,weight:.medium))
            .foregroundStyle(color)
            .frame(width:42,height:42)
            .background(color.opacity(0.10),in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .accessibilityHidden(true)
    }
}

struct SectionCaption:View {
    let title:String
    init(_ title:String) {self.title=title}
    var body:some View {
        Text(title).font(.system(size:16,weight:.semibold,design:.rounded))
            .accessibilityAddTraits(.isHeader)
    }
}

struct Guidance:View {
    let text:String
    var body:some View {
        Text(text).font(.body).foregroundStyle(.primary.opacity(0.76))
            .fixedSize(horizontal:false,vertical:true).lineSpacing(2)
    }
}

struct StepLine:View {
    let number:Int
    let detail:String
    init(_ number:Int,_ detail:String) {self.number=number;self.detail=detail}
    var body:some View {
        HStack(alignment:.top,spacing:10) {
            Text(String(number)).font(.callout.weight(.semibold)).foregroundStyle(KiwyStyle.tint)
                .frame(width:21,height:21).background(KiwyStyle.tint.opacity(0.10),in:Circle())
            Text(detail).fixedSize(horizontal:false,vertical:true).lineSpacing(2).padding(.top,2)
        }.accessibilityElement(children:.combine)
    }
}

struct StateBadge:View {
    let text:String
    let symbol:String
    var color:Color=KiwyStyle.tint
    var body:some View {
        Label(text,systemImage:symbol).font(.callout.weight(.medium))
            .foregroundStyle(color)
            .padding(.vertical,5).padding(.horizontal,9)
            .background(color.opacity(0.10),in:Capsule())
    }
}

struct Notice:View {
    let message:String
    var body:some View {
        HStack(alignment:.top,spacing:9) {
            Image(systemName:"info.circle.fill").foregroundStyle(KiwyStyle.tint).accessibilityHidden(true)
            Text(message).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
        .padding(13).frame(maxWidth:.infinity,alignment:.leading)
        .background(KiwyStyle.tint.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
    }
}

struct PanelStyle:ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content:Content)->some View {
        content.padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .background(KiwyStyle.panel,in:RoundedRectangle(cornerRadius:12,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:12,style:.continuous)
                .stroke(.primary.opacity(contrast == .increased ? 0.42:0.09),lineWidth:1))
    }
}
extension View {
    func card()->some View {modifier(PanelStyle())}
}

enum ComputerName {
    static let local=Host.current().localizedName ?? "Esta Mac"
}

struct KiwyAction:ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .font(.system(size:13,weight:.semibold))
            .padding(.horizontal,14)
            .frame(minHeight:36)
            .foregroundStyle(KiwyStyle.onTint)
            .background(KiwyStyle.tint.opacity(configuration.isPressed ? 0.75:1),
                        in:RoundedRectangle(cornerRadius:10,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:11).inset(by:-3)
                .stroke(focused ? Color(nsColor:.keyboardFocusIndicatorColor):.clear,lineWidth:2))
            .opacity(enabled ? 1:0.58)
            .contentShape(Rectangle())
    }
}
