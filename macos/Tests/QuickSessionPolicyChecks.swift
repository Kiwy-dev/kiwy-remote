// Reads the same matrix as the Android checks. Run from the macos folder.
import Foundation

@main enum QuickSessionPolicyChecks {
    static func main()throws {
        let path=CommandLine.arguments.count>1 ? CommandLine.arguments[1]:"../tests/direct/session-permissions.txt"
        let text=try String(contentsOfFile:path,encoding:.utf8)
        var lines=text.components(separatedBy:"\n")
        if lines.last=="" {lines.removeLast()}
        precondition(lines.count>=18,"The matrix needs at least 18 rows")
        precondition(Set(lines).count==lines.count,"Repeated row")
        var seen=[Set<Bool>](repeating:[],count:4)
        for (index,line) in lines.enumerated() {
            let columns=line.components(separatedBy:" ")
            precondition(columns.count==11 && columns.allSatisfy{$0=="0" || $0=="1"},"Invalid row \(index+1)")
            let bits=columns.map{$0=="1"}
            let rule=QuickSessionPolicy(incoming:bits[0],temporary:bits[1],trusted:bits[2],automatic:bits[3],
                                        negotiating:bits[4],exchanged:bits[5],verified:bits[6])
            let result=[rule.mayAuto,rule.mayOpen,rule.mayFinish,rule.mayRemember]
            precondition(result==Array(bits[7...]),"Row \(index+1): \(line) produced \(result)")
            for output in result.indices {seen[output].insert(result[output])}
        }
        precondition(seen.allSatisfy{$0.count==2},"Each output needs an allowed and a denied row")
        print("PASS · \(lines.count) combinaciones de sesión y permisos de la matriz compartida")
    }
}
