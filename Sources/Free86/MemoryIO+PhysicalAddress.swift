public class CommonIO<A: PhysicalAddress, E: FixedWidthInteger & UnsignedInteger>: IsolatedIO {
    public typealias Address = A
    public typealias Element = E

    public var mapping: [A: AnyIOPort]

    public init() { mapping = [:] }
}

public class MemoryIO<A: PhysicalAddress> {
    public private(set) var count = 0

    private var bank: [AnyMemoryBank<A>]

    public init<B: MemoryBank>(bank: B, capacity: Int = 1024 * 1024) where B.Address == A {
        self.bank = [AnyMemoryBank<A>](repeating: AnyMemoryBank<A>(erasing: bank), count: capacity)
    }

    public subscript(address: A) -> Byte {
        get {
            guard
                bank.count * A.bankSize > address
            else { return .zero }
            let index = Int(address >> A.bankIndexShift)
            let offset = address & A(A.bankOffsetMask)
            return bank[index][offset]
        }
        set {
            guard
                bank.count * A.bankSize > address
            else { return }
            let index = Int(address >> A.bankIndexShift)
            let offset = address & A(A.bankOffsetMask)
            bank[index][offset] = newValue
        }
    }

    @discardableResult
    public func register<B: MemoryBank>(bank: B, at address: A) -> Bool where B.Address == A {
        guard
            self.bank.count * A.bankSize > address
        else { return false }
        let index = Int(address >> A.bankIndexShift)
        self.bank[index] = AnyMemoryBank<A>(erasing: bank)
        count += A.bankSize
        return true
    }
}

public protocol IsolatedIO {
    associatedtype Address: PhysicalAddress
    associatedtype Element: FixedWidthInteger & UnsignedInteger
    var mapping: [Address: AnyIOPort] { get set }
    subscript (address: Address) -> Element { get set }
    mutating func register<P: IOPort>(port: P, at address: Address)
}

extension IsolatedIO {
    public subscript (address: Address) -> Element {
        get {
            guard let port = mapping[address] else { return .zero }
            return port.rd()
        }
        set {
            guard let port = mapping[address] else { return }
            port.wr(newValue)
        }
    }

    public mutating func register<P: IOPort>(port: P, at address: Address) {
        mapping[address] = AnyIOPort(erasing: port)
    }
}

/// only byte-type IO ports permitted for memory-mapped IO since memory is also byte-typed
public class IOBank<A: PhysicalAddress>: MemoryBank {
    public typealias Address = A

    private var mapping: [A: AnyIOPort] = [:]

    public init() { }

    public subscript (address: A) -> Byte {
        get {
            guard let port = mapping[address] else { return .zero }
            return port.rd()
        }
        set {
            guard let port = mapping[address] else { return }
            port.wr(newValue)
        }
    }

    public func register<P: IOPort>(port: P, at address: A) where P.Element == Byte {
        mapping[address] = AnyIOPort(erasing: port)
    }
}

/// type-erasing adapter for any IOPort type
public class AnyIOPort {
    private let _rd: () -> UInt64
    private let _wr: (UInt64) -> Void

    public init<P: IOPort>(erasing port: P) {
        _rd = { UInt64(truncatingIfNeeded: port.rd()) }
        _wr = { value in
            guard
                let converted = P.Element(exactly: value)
            else { return }
            port.wr(converted)
        }
    }

    public func rd<T: FixedWidthInteger & UnsignedInteger>() -> T {
        guard
            let converted = T(exactly: _rd())
        else { return .zero }
        return converted
    }

    public func wr<T: FixedWidthInteger & UnsignedInteger>(_ value: T) {
        _wr(UInt64(truncatingIfNeeded: value))
    }
}

public protocol IOPort {
    associatedtype Element: FixedWidthInteger & UnsignedInteger
    func rd() -> Element
    func wr(_ iodata: Element)
}

/// type-erasing adapter for any MemoryBank type
class AnyMemoryBank<A: PhysicalAddress>: MemoryBank {
    typealias Address = A

    private let _get: (A) -> Byte
    private let _set: (A, Byte) -> Void

    init<B: MemoryBank>(erasing bank: B) where B.Address == A {
        var _bank = bank
        _get = { address in _bank[address] }
        _set = { address, byte in _bank[address] = byte }
    }

    subscript(address: A) -> Byte {
        get { _get(address) }
        set { _set(address, newValue) }
    }
}

public protocol MemoryBank {
    associatedtype Address: PhysicalAddress
    subscript(address: Address) -> Byte { get set }
}

public class DefaultBank<A: PhysicalAddress>: MemoryBank {
    public typealias Address = A

    public init() { }

    public subscript(address: A) -> Byte {
        get { .zero }
        set { }
    }
}

public class RAMBank<A: PhysicalAddress>: MemoryBank {
    public typealias Address = A

    private var bank: [Byte]

    public init(fill: Byte = .zero) {
        bank = [Byte](repeating: fill, count: A.bankSize)
    }

    public subscript(address: A) -> Byte {
        get { bank[Int(address & A(A.bankOffsetMask))] }
        set { bank[Int(address & A(A.bankOffsetMask))] = newValue }
    }
}

public class ROMBank<A: PhysicalAddress>: MemoryBank {
    public typealias Address = A

    private var bank: [Byte]

    public init(bytes: [Byte]) {
        let count = min(bytes.count, A.bankSize)
        bank = [Byte](repeating: .zero, count: A.bankSize)
        bank.replaceSubrange(0..<count, with: bytes.prefix(count))
    }

    public subscript(address: A) -> Byte {
        get { bank[Int(address & A(A.bankOffsetMask))] }
        set { }
    }
}

public protocol PhysicalAddress: UnsignedInteger {
    static var bankSize: Int { get }
    static var bankIndexShift: Int { get }
    static var bankOffsetMask: Int { get }
}

extension DWord: PhysicalAddress {
    public static var bankSize: Int { 0x01000 }  // 4 kB
    public static var bankIndexShift: Int { 12 }
    public static var bankOffsetMask: Int { 0x00FFF }
}

extension QWord: PhysicalAddress {
    public static var bankSize: Int { 0x20000 }   // 128 kB
    public static var bankIndexShift: Int { 17 }
    public static var bankOffsetMask: Int { 0x1FFFF }
}
