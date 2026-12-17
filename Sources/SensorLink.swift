import Darwin
import Foundation
import Network
import Security

// A pairing code lives for one listener. No discovery, persistent keys or
// camera payloads are needed to establish a link.
private struct SensorCode {
    let address:IPv4Address
    let port:NWEndpoint.Port
    let key:Data
    var text:String {"mirror1:\(address):\(port.rawValue):\(key.base64EncodedString())"}

    static func parse(_ code:String)->SensorCode? {
        guard code.utf8.count<=100 else {return nil}
        let fields=code.split(separator:":",omittingEmptySubsequences:false)
        guard fields.count==4,fields[0]=="mirror1",
              let ip=IPv4Address(String(fields[1])),local(ip),
              let number=UInt16(fields[2]),number>0,let port=NWEndpoint.Port(rawValue:number),
              let key=Data(base64Encoded:String(fields[3])),key.count==32 else {return nil}
        return SensorCode(address:ip,port:port,key:key)
    }

    static func local(_ ip:IPv4Address)->Bool {
        let b=ip.rawValue
        return b[0]==10 || (b[0]==192 && b[1]==168) || (b[0]==172 && (16...31).contains(b[1])) ||
            (b[0]==169 && b[1]==254) || (b[0]==100 && (64...127).contains(b[1])) || ip == .loopback
    }

    static func lanAddress()->IPv4Address? {
        #if SENSOR_LINK_LOOPBACK
        return .loopback
        #else
        var first:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first)==0,let first else {return nil}
        defer {freeifaddrs(first)}
        var candidates=[(String,IPv4Address)]()
        var cursor:UnsafeMutablePointer<ifaddrs>?=first
        while let entry=cursor {
            let item=entry.pointee
            cursor=item.ifa_next
            guard let sa=item.ifa_addr,sa.pointee.sa_family==AF_INET,
                  item.ifa_flags & UInt32(IFF_UP|IFF_RUNNING)==UInt32(IFF_UP|IFF_RUNNING) else {continue}
            let name=String(cString:item.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else {continue}
            var addr=sa.withMemoryRebound(to:sockaddr_in.self,capacity:1){$0.pointee.sin_addr}
            guard let ip=IPv4Address(Data(bytes:&addr,count:4)),local(ip) else {continue}
            candidates.append((name,ip))
        }
        return candidates.sorted { a,b in
            if a.1.isLinkLocal != b.1.isLinkLocal {return !a.1.isLinkLocal}
            if a.0.hasPrefix("en") != b.0.hasPrefix("en") {return a.0.hasPrefix("en")}
            return a.0 < b.0
        }.first?.1
        #endif
    }
}

// All socket state lives on the main queue. TCP is length-framed inside
// authenticated TLS. Control packets never carry image bytes.
private final class SensorSocket {
    enum Kind:UInt8 {case ping=1,pong,frame,ack}
    static let limit=1_000_000
    static let suite=tls_ciphersuite_t(rawValue:UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
    static var now:Double {ProcessInfo.processInfo.systemUptime}
    static func parameters(_ key:Data)->NWParameters {
        let tls=NWProtocolTLS.Options(),tcp=NWProtocolTCP.Options()
        let options=tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options,.TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options,.TLSv12)
        sec_protocol_options_set_tls_resumption_enabled(options,false)
        sec_protocol_options_append_tls_ciphersuite(options,suite)
        let secret=key.withUnsafeBytes{DispatchData(bytes:$0)}
        let identity=Data("mirror1".utf8).withUnsafeBytes{DispatchData(bytes:$0)}
        sec_protocol_options_add_pre_shared_key(options,secret as __DispatchData,identity as __DispatchData)
        tcp.noDelay=true
        let parameters=NWParameters(tls:tls,tcp:tcp)
        parameters.prohibitedInterfaceTypes=[.cellular]
        return parameters
    }

    let id=UUID().uuidString
    var ready:(()->Void)?
    var packet:((Kind,Double,Data)->Void)?
    var closed:(()->Void)?
    var tick:(()->Void)?
    private let connection:NWConnection
    private var timer:Timer?
    private var seen=now
    private var stopped=false
    init(_ connection:NWConnection) {self.connection=connection}
    deinit {timer?.invalidate();connection.cancel()}

    func start() {
        timer=Timer.scheduledTimer(withTimeInterval:2,repeats:true){[weak self] _ in
            guard let self else {return}
            if Self.now-self.seen>10 {self.close()}
            else {self.tick?()}
        }
        connection.stateUpdateHandler={ [weak self] state in
            guard let self,!self.stopped else {return}
            switch state {
            case .ready:
                guard let tls=self.connection.metadata(definition:NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
                      sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata)==Self.suite
                else {self.close();return}
                self.seen=Self.now
                self.ready?()
                self.readHeader()
            // The iOS local-network consent sheet can temporarily remove
            // the route. Keep the initial connection alive through that prompt.
            case .waiting(.posix(.ENETDOWN)):break
            case .waiting,.failed,.cancelled:self.close()
            default:break
            }
        }
        connection.start(queue:.main)
    }

    func close() {
        guard !stopped else {return}
        stopped=true
        timer?.invalidate()
        connection.stateUpdateHandler=nil
        connection.cancel()
        closed?()
    }

    func write(_ kind:Kind,time:Double=0,data:Data=Data()) {
        guard !stopped else {return}
        var bytes=Data([kind.rawValue])
        withUnsafeBytes(of:UInt32(data.count).bigEndian){bytes.append(contentsOf:$0)}
        withUnsafeBytes(of:time.bitPattern.bigEndian){bytes.append(contentsOf:$0)}
        bytes.append(data)
        connection.send(content:bytes,completion:.contentProcessed{[weak self] error in
            if error != nil {self?.close()}
        })
    }

    private func readHeader() {
        guard !stopped else {return}
        connection.receive(minimumIncompleteLength:13,maximumLength:13){[weak self] header,_,_,error in
            guard let self,!self.stopped else {return}
            guard error==nil,let header,header.count==13,let kind=Kind(rawValue:header[0])
            else {self.close();return}
            let count=Int(header.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:1,as:UInt32.self).bigEndian})
            let time=Double(bitPattern:header.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:5,as:UInt64.self).bigEndian})
            guard time.isFinite,time>=0,(kind == .frame ? (1...Self.limit).contains(count):count==0)
            else {self.close();return}
            self.seen=Self.now
            if count==0 {self.packet?(kind,time,Data());self.readHeader();return}
            self.connection.receive(minimumIncompleteLength:count,maximumLength:count){[weak self] bytes,_,_,error in
                guard let self,!self.stopped else {return}
                guard error==nil,let bytes,bytes.count==count else {self.close();return}
                self.packet?(kind,time,bytes)
                self.readHeader()
            }
        }
    }
}

final class SensorHub {
    var onCode:((String?)->Void)?
    var onCount:((Int)->Void)?
    var onFrame:((String,Data,Double)->Void)?
    var onLeave:((String)->Void)?
    private var listener:NWListener?
    private var peers=[String:SensorSocket]()
    private var linked=Set<String>()

    deinit {listener?.cancel()}
    func start() {
        guard Thread.isMainThread else {DispatchQueue.main.async{[weak self] in self?.start()};return}
        guard listener==nil else {return}
        var key=Data(count:32)
        guard let ip=SensorCode.lanAddress(),
              key.withUnsafeMutableBytes({SecRandomCopyBytes(kSecRandomDefault,32,$0.baseAddress!)})==errSecSuccess
        else {onCode?(nil);return}
        let parameters=SensorSocket.parameters(key)
        parameters.requiredLocalEndpoint = .hostPort(host:.ipv4(ip),port:.any)
        guard let server=try? NWListener(using:parameters) else {onCode?(nil);return}
        listener=server
        server.stateUpdateHandler={ [weak self,weak server] status in
            guard let self,let server,self.listener===server else {return}
            switch status {
            case .ready:
                guard let port=server.port else {self.stop();return}
                self.onCode?(SensorCode(address:ip,port:port,key:key).text)
            case .failed,.cancelled:self.stop()
            default:break
            }
        }
        server.newConnectionHandler={ [weak self,weak server] incoming in
            guard let self,let server,self.listener===server,self.peers.count<3
            else {incoming.cancel();return}
            self.accept(incoming)
        }
        server.start(queue:.main)
    }

    private func accept(_ incoming:NWConnection) {
        let peer=SensorSocket(incoming),id=peer.id
        peers[id]=peer
        var sent:Double?,offset:Double?,bestRTT=Double.infinity,lastCapture = -Double.infinity
        let ping={ [weak peer] in
            guard let peer,sent==nil else {return}
            sent=SensorSocket.now
            peer.write(.ping)
        }
        peer.ready={ [weak peer] in peer?.tick=ping;ping() }
        peer.packet={ [weak self,weak peer] kind,time,data in
            guard let self,let peer else {return}
            let now=SensorSocket.now
            switch kind {
            case .pong:
                guard let start=sent else {peer.close();return}
                sent=nil
                // Midpoint of a short round trip maps phone uptime onto
                // Mac uptime. The original capture time survives encoding,
                // backpressure and variable network transit on every frame.
                let rtt=now-start
                if rtt<bestRTT+0.005 {
                    offset=(start+now)*0.5-time
                    bestRTT=min(bestRTT,rtt)
                }
                if self.linked.insert(id).inserted {self.onCount?(self.linked.count)}
            case .frame:
                guard let offset else {peer.close();return}
                let captured=time+offset
                if captured>lastCapture,(-0.15...1.0).contains(now-captured) {
                    lastCapture=min(now,captured)
                    self.onFrame?(id,data,lastCapture)
                }
                peer.write(.ack)
            default:peer.close()
            }
        }
        peer.closed={ [weak self] in
            guard let self else {return}
            self.peers[id]=nil
            if self.linked.remove(id) != nil {
                self.onLeave?(id)
                self.onCount?(self.linked.count)
            }
        }
        peer.start()
    }

    func stop() {
        guard Thread.isMainThread else {DispatchQueue.main.async{[weak self] in self?.stop()};return}
        listener?.cancel()
        listener=nil
        for peer in Array(peers.values) {peer.close()}
        onCode?(nil)
    }
}

final class SensorSender {
    var onStatus:((String)->Void)?
    private var socket:SensorSocket?
    private var linked=false
    // Capture may run off-main. At most one frame waits for an ACK and
    // one recent replacement waits here, including while the UI is busy.
    private let lock=NSLock()
    private var enabled=false
    private var pending:(Data,Double)?
    private var busy=false

    func connect(_ code:String) {
        guard Thread.isMainThread else {DispatchQueue.main.async{[weak self] in self?.connect(code)};return}
        disconnect()
        guard let c=SensorCode.parse(code) else {onStatus?("Failed");return}
        let remote=NWConnection(host:.ipv4(c.address),port:c.port,using:SensorSocket.parameters(c.key))
        let peer=SensorSocket(remote)
        socket=peer
        peer.packet={ [weak self,weak peer] kind,_,_ in
            guard let self,let peer,self.socket===peer else {return}
            switch kind {
            case .ping:
                peer.write(.pong,time:SensorSocket.now)
                if !self.linked {
                    self.linked=true
                    self.lock.withLock{self.enabled=true}
                    self.onStatus?("Linked")
                }
            case .ack where self.linked:self.flush()
            default:peer.close()
            }
        }
        peer.closed={ [weak self,weak peer] in
            guard let self,let peer,self.socket===peer else {return}
            let status=self.linked ? "Offline":"Failed"
            self.disconnect()
            self.onStatus?(status)
        }
        peer.start()
        onStatus?("Connecting")
    }

    func send(_ frame:Data,at time:Double) {
        guard (1...SensorSocket.limit).contains(frame.count),time.isFinite,time>=0 else {return}
        let wake=lock.withLock {
            guard enabled else {return false}
            pending=(frame,time)
            if busy {return false}
            busy=true
            return true
        }
        if wake {DispatchQueue.main.async{[weak self] in self?.flush()}}
    }

    private func flush() {
        guard linked,let socket else {return}
        let next=lock.withLock {
            let value=pending
            pending=nil
            if value==nil {busy=false}
            return value
        }
        if let (frame,time)=next {socket.write(.frame,time:time,data:frame)}
    }

    private func disconnect() {
        let old=socket
        socket=nil
        old?.close()
        linked=false
        lock.withLock {enabled=false;pending=nil;busy=false}
    }

    func stop() {
        guard Thread.isMainThread else {DispatchQueue.main.async{[weak self] in self?.stop()};return}
        disconnect()
        onStatus?("Offline")
    }
}
