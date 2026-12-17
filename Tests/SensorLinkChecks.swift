import Foundation

#if !SENSOR_LINK_LOOPBACK
#error("Only run the transport tests with loopback binding")
#endif

@main enum SensorLinkChecks {
    static func wait(_ label:String,_ condition:()->Bool) {
        let until=Date().addingTimeInterval(4)
        while !condition() && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.01))}
        precondition(condition(),label)
    }
    static func main() {
        let hub=SensorHub()
        let phones=(0...3).map{_ in SensorSender()}
        var code:String?,count=0,states=Array(repeating:"",count:phones.count)
        var received=[(String,Data,Double)](),left=[String]()
        hub.onCode={precondition(Thread.isMainThread);code=$0}
        hub.onFrame={precondition(Thread.isMainThread);received.append(($0,$1,$2))}
        hub.onCount={precondition(Thread.isMainThread);count=$0}
        hub.onLeave={precondition(Thread.isMainThread);left.append($0)}
        for (i,phone) in phones.enumerated() {
            phone.onStatus={precondition(Thread.isMainThread);states[i]=$0}
        }
        hub.start()
        wait("listener ready"){code != nil}
        let original=code!
        precondition(original.hasPrefix("mirror1:127.0.0.1:"))
        let bad=phones[3]
        for text in ["", "mirror1:example.com:10:abc", "mirror1:127.0.0.1:0:AAA="] {
            bad.connect(text)
            precondition(states[3]=="Failed")
        }
        let prefix=original.prefix(through:original.lastIndex(of:":")!)
        bad.connect(prefix+Data(repeating:0,count:32).base64EncodedString())
        bad.send(Data([99]),at:ProcessInfo.processInfo.systemUptime)
        wait("wrong key failed closed"){states[3]=="Failed"}
        precondition(count==0 && received.isEmpty && left.isEmpty)
        print("PASS malformed codes and incorrect TLS key rejected")

        for phone in phones.prefix(3) {phone.connect(original)}
        wait("three authenticated senders"){count==3 && states.prefix(3).allSatisfy{$0=="Linked"}}
        bad.connect(original)
        wait("fourth denied"){states[3]=="Failed"}
        precondition(count==3)
        let now=ProcessInfo.processInfo.systemUptime
        for (index,phone) in phones.prefix(3).enumerated() {
            phone.send(Data([UInt8(index)]),at:now-0.07)
        }
        wait("received independent frames"){received.count==3}
        precondition(Set(received.map{$0.0}).count==3 && Set(received.map{$0.1})==Set([Data([0]),Data([1]),Data([2])]))
        precondition(received.allSatisfy{abs($0.2-(now-0.07))<0.04})
        let first=received.first{$0.1==Data([0])}!.0
        let full=Data(repeating:42,count:1_000_000)
        phones[0].send(full,at:ProcessInfo.processInfo.systemUptime)
        wait("maximum frame decoded"){received.count==4}
        precondition(received.last!.0==first && received.last!.1==full)
        phones[0].send(Data(repeating:42,count:1_000_001),at:ProcessInfo.processInfo.systemUptime)
        phones[0].send(Data([66]),at:.nan)
        RunLoop.main.run(until:Date().addingTimeInterval(0.08))
        precondition(received.count==4)
        for n in 0..<200 {
            phones[0].send(Data([UInt8(n)]),at:ProcessInfo.processInfo.systemUptime)
        }
        wait("newest frame wins"){received.last?.1==Data([199])}
        precondition(received.count==5)
        print("PASS three links, capture time, stable IDs, payload bounds, backpressure and peer limit")
        phones[0].stop()
        wait("one phone stopped"){count==2 && left==[first]}
        bad.connect(original)
        wait("vacated slot reused"){count==3 && states[3]=="Linked"}
        hub.stop()
        wait("stop disconnects all"){count==0 && left.count==4 && states.allSatisfy{$0=="Offline"}}
        precondition(code==nil)
        hub.start()
        wait("listener restarted"){code != nil}
        precondition(code!.split(separator:":").last != original.split(separator:":").last)
        bad.connect(code!)
        wait("new key works"){states[3]=="Linked" && count==1}
        bad.stop()
        hub.stop()
        print("PASS disconnect, replacement, shutdown and key rotation")
    }
}
