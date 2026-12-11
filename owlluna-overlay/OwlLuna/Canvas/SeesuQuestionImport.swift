import Foundation
import CoreGraphics
import PDFKit

/// Imports only the named extension stamp. The original PDF and its unrelated annotations
/// remain untouched. The movable asset is a standalone PDF containing the appearance form
/// and its reachable resource graph, not a screenshot or a crop of the source page.
enum SeesuQuestionImport {
    static func add(to pages: inout [NotebookPage], from url: URL) {
        guard let pdf = CGPDFDocument(url as CFURL) else { return }
        var kit: PDFDocument?
        for position in pages.indices {
            guard case .pdf(_, let index) = pages[position].background,
                  let sheet = pdf.page(at:index+1), let dict = sheet.dictionary else { continue }
            var annotations: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(dict,"Annots",&annotations), let annotations else { continue }
            let display = PageRenderer.displaySize(of:sheet)
            guard display.width > 0, display.height > 0 else { continue }
            let transform = sheet.getDrawingTransform(.cropBox,rect:CGRect(origin:.zero,size:display),rotate:0,preserveAspectRatio:true)
            var items: [PageItem] = [], excluded: [CGRect] = []
            for i in 0..<CGPDFArrayGetCount(annotations) {
                var annotation: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(annotations,i,&annotation), let annotation,
                      name(annotation,"Subtype") == "Stamp", isQuestion(annotation),
                      let rect = rect(annotation,"Rect"), rect.width > 0, rect.height > 0 else { continue }
                var flags: CGPDFInteger = 0
                _ = CGPDFDictionaryGetInteger(annotation,"F",&flags)
                guard flags & 34 == 0, let appearance = appearance(annotation) else { continue }
                // PDFKit is used by the existing background annotation renderer. Verify that
                // the converted annotation has an unambiguous counterpart before suppressing it.
                if kit == nil { kit = PDFDocument(url:url) }
                guard let page = kit?.page(at:index),
                      page.annotations.filter({ $0.type == "Stamp" && sameRect($0.bounds,rect) }).count == 1 else { continue }
                let shown = rect.applying(transform).standardized
                guard shown.width > 0, shown.height > 0, shown.width.isFinite, shown.height.isFinite,
                      shown.intersects(CGRect(origin:.zero,size:display)),
                      let data = AppearancePDF.make(appearance,rect:rect,shown:shown,toDisplay:transform),
                      let provider = CGDataProvider(data:data as CFData),
                      let extracted = CGPDFDocument(provider), extracted.numberOfPages == 1,
                      extracted.page(at:1) != nil else { continue }
                let file = "\(UUID().uuidString).pdf"
                do {
                    try data.write(to:url.deletingLastPathComponent().appendingPathComponent(file),options:.atomic)
                } catch { continue }
                let area = CGRect(x:shown.minX,y:display.height-shown.maxY,width:shown.width,height:shown.height)
                var item = PageItem(content:.image(file:file),center:CGPoint(x:area.midX,y:area.midY),size:area.size)
                item.raw["seesuQuestion"] = .bool(true)
                items.append(item)
                excluded.append(rect)
            }
            if !items.isEmpty {
                // Store independently of the objects: deleting or moving one must never reveal
                // its old annotation. The original document remains an immutable source asset.
                pages[position].items += items
                pages[position].seesuQuestionRects = excluded
            }
        }
    }

    static func sameRect(_ a: CGRect,_ b: CGRect) -> Bool {
        let a = a.standardized, b = b.standardized
        return abs(a.minX-b.minX)<0.05 && abs(a.minY-b.minY)<0.05 &&
               abs(a.width-b.width)<0.05 && abs(a.height-b.height)<0.05
    }

    private static func name(_ d:CGPDFDictionaryRef,_ key:String) -> String? {
        var n: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(d,key,&n), let n { return String(cString:n) }
        var str: CGPDFStringRef?
        if CGPDFDictionaryGetString(d,key,&str), let str, let text = CGPDFStringCopyTextString(str) { return text as String }
        return nil
    }

    private static func isQuestion(_ d:CGPDFDictionaryRef) -> Bool {
        if name(d,"Name") == "SeesuQuestion" { return true }
        if let id = name(d,"NM"), id == "SeesuQuestion" || id.hasPrefix("SeesuQuestion-") { return true }
        return name(d,"T") == "SeesuQuestion" || name(d,"Contents") == "SeesuQuestion"
    }

    private static func appearance(_ d:CGPDFDictionaryRef) -> CGPDFStreamRef? {
        var ap:CGPDFDictionaryRef?, normal:CGPDFStreamRef?
        guard CGPDFDictionaryGetDictionary(d,"AP",&ap), let ap else { return nil }
        if CGPDFDictionaryGetStream(ap,"N",&normal) { return normal }
        var states:CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(ap,"N",&states), let states,
              let state = name(d,"AS"), CGPDFDictionaryGetStream(states,state,&normal) else { return nil }
        return normal
    }

    fileprivate static func numbers(_ d:CGPDFDictionaryRef,_ key:String,count:Int) -> [CGFloat]? {
        var a:CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(d,key,&a), let a, CGPDFArrayGetCount(a) == count else { return nil }
        var values:[CGFloat] = []
        for i in 0..<count {
            var n:CGPDFReal = 0
            guard CGPDFArrayGetNumber(a,i,&n), n.isFinite, abs(n)<1e9 else { return nil }
            values.append(n)
        }
        return values
    }
    fileprivate static func rect(_ d:CGPDFDictionaryRef,_ key:String) -> CGRect? {
        guard let v = numbers(d,key,count:4) else { return nil }
        return CGRect(x:v[0],y:v[1],width:v[2]-v[0],height:v[3]-v[1]).standardized
    }
}

extension NotebookPage {
    var seesuQuestionRects: [CGRect] {
        get {
            (extra["seesuQuestionRects"]?.arrayValue ?? []).compactMap { value in
                guard let a = value.arrayValue, a.count == 4 else { return nil }
                let n = a.compactMap(\.doubleValue)
                guard n.count == 4, n.allSatisfy({ $0.isFinite }), n[2] > 0, n[3] > 0 else { return nil }
                return CGRect(x:n[0],y:n[1],width:n[2],height:n[3])
            }
        }
        set {
            extra["seesuQuestionRects"] = newValue.isEmpty ? nil : .array(newValue.map { r in
                .array([r.minX,r.minY,r.width,r.height].map { .number(Double($0)) })
            })
        }
    }
}
extension PageItem {
    var isSeesuQuestion: Bool { raw["seesuQuestion"]?.boolValue == true }
}

/// A small, bounded PDF graph exporter. Core Graphics resolves indirect objects and
/// decodes streams; preserve DCT/JPX image encodings, but never turn a form or font
/// into an image. Each complex object is allocated before its children to handle
/// shared resources and cyclic font/resource graphs. Unsupported or malformed
/// appearances fail closed, leaving the original annotation visible.
private final class AppearancePDF {
    private enum Failed: Error { case invalid }
    private final class Entries {
        var values: [(String,CGPDFObjectRef)] = []
    }
    private var objects: [Data?] = Array(repeating:nil,count:4)
    private var refs: [Data:Int] = [:]
    private var total = 0
    private let limit = 96 * 1024 * 1024

    static func make(_ form:CGPDFStreamRef,rect:CGRect,shown:CGRect,toDisplay:CGAffineTransform) -> Data? {
        do { return try AppearancePDF().write(form,rect:rect,shown:shown,toDisplay:toDisplay) }
        catch { return nil }
    }

    private static func ascii(_ s:String) -> Data { Data(s.utf8) }
    private static func num(_ n:CGFloat) -> String {
        String(format:"%.10f",locale:Locale(identifier:"en_US_POSIX"),Double(n))
    }
    private static func pdfName(_ s:String) -> String {
        "/" + s.utf8.map { c in
            (33...126).contains(c) && ![35,37,40,41,47,60,62,91,93,123,125].contains(c)
                ? String(UnicodeScalar(c)) : String(format:"#%02X",Int(c))
        }.joined()
    }

    // Core Graphics PDF handles are SDK-specific opaque reference types. Preserve their
    // identity without requiring conversion to OpaquePointer or retaining CF objects.
    private func identity<T>(_ value:T,kind:UInt8) -> Data {
        var key = Data([kind])
        withUnsafeBytes(of:value) { key.append(contentsOf:$0) }
        return key
    }

    private func reserve(_ pointer:Data) throws -> Int {
        guard objects.count < 20000 else { throw Failed.invalid }
        objects.append(nil)
        let id = objects.count
        refs[pointer] = id
        return id
    }
    private func set(_ id:Int,_ data:Data) throws {
        guard data.count <= limit-total else { throw Failed.invalid }
        total += data.count
        objects[id-1] = data
    }
    private func stream(_ bytes:Data,dict:String) -> Data {
        var out = Self.ascii("<< \(dict) /Length \(bytes.count) >>\nstream\n")
        out.append(bytes); out.append(Self.ascii("\nendstream"))
        return out
    }
    private func entries(_ dict:CGPDFDictionaryRef) -> [(String,CGPDFObjectRef)] {
        let box = Entries()
        CGPDFDictionaryApplyFunction(dict,{ key,value,info in
            guard let info else { return }
            let box = Unmanaged<Entries>.fromOpaque(info).takeUnretainedValue()
            box.values.append((String(cString:key),value))
        },Unmanaged.passUnretained(box).toOpaque())
        return box.values
    }
    private func dictionary(_ d:CGPDFDictionaryRef,omit:Set<String> = [],depth:Int) throws -> String {
        guard depth < 80 else { throw Failed.invalid }
        var parts:[String] = []
        for (key,value) in entries(d) where !omit.contains(key) {
            parts.append(Self.pdfName(key)+" "+(try object(value,depth:depth+1)))
        }
        return parts.joined(separator:" ")
    }

    private func formRef(_ value:CGPDFStreamRef,depth:Int) throws -> Int {
        let key = identity(value,kind:0)
        if let id = refs[key] { return id }
        guard depth < 80, let dict = CGPDFStreamGetDictionary(value) else { throw Failed.invalid }
        var external: CGPDFObjectRef?
        guard !CGPDFDictionaryGetObject(dict,"F",&external) else { throw Failed.invalid }
        let id = try reserve(key)
        var format = CGPDFDataFormat.raw
        guard let raw = CGPDFStreamCopyData(value,&format) else { throw Failed.invalid }
        let data = raw as Data
        guard data.count <= limit-total else { throw Failed.invalid }
        var contents = try dictionary(dict,omit:["Length","Filter","DecodeParms","DL","F","FFilter","FDecodeParms"],depth:depth+1)
        switch format.rawValue {
        case 0: break
        case 1: contents += " /Filter /DCTDecode"
        case 2: contents += " /Filter /JPXDecode"
        default: throw Failed.invalid
        }
        try set(id,stream(data,dict:contents))
        return id
    }

    private func object(_ value:CGPDFObjectRef,depth:Int) throws -> String {
        guard depth < 80 else { throw Failed.invalid }
        switch CGPDFObjectGetType(value) {
        case .null: return "null"
        case .boolean:
            var v:CGPDFBoolean = 0
            guard CGPDFObjectGetValue(value,.boolean,&v) else { throw Failed.invalid }
            return v == 0 ? "false" : "true"
        case .integer:
            var v:CGPDFInteger = 0
            guard CGPDFObjectGetValue(value,.integer,&v) else { throw Failed.invalid }
            return String(v)
        case .real:
            var v:CGPDFReal = 0
            guard CGPDFObjectGetValue(value,.real,&v), v.isFinite, abs(v)<1e12 else { throw Failed.invalid }
            return Self.num(v)
        case .name:
            var v:UnsafePointer<CChar>?
            guard CGPDFObjectGetValue(value,.name,&v), let v else { throw Failed.invalid }
            return Self.pdfName(String(cString:v))
        case .string:
            var v:CGPDFStringRef?
            guard CGPDFObjectGetValue(value,.string,&v), let v else { throw Failed.invalid }
            let count = CGPDFStringGetLength(v)
            guard count <= limit else { throw Failed.invalid }
            if count == 0 { return "<>" }
            guard let ptr = CGPDFStringGetBytePtr(v) else { throw Failed.invalid }
            return "<"+UnsafeBufferPointer(start:ptr,count:count).map { String(format:"%02X",Int($0)) }.joined()+">"
        case .array:
            var a:CGPDFArrayRef?
            guard CGPDFObjectGetValue(value,.array,&a), let a else { throw Failed.invalid }
            let key = identity(a,kind:1)
            if let id = refs[key] { return "\(id) 0 R" }
            let id = try reserve(key)
            guard CGPDFArrayGetCount(a) <= 100000 else { throw Failed.invalid }
            var parts:[String] = []
            for i in 0..<CGPDFArrayGetCount(a) {
                var child:CGPDFObjectRef?
                guard CGPDFArrayGetObject(a,i,&child), let child else { throw Failed.invalid }
                parts.append(try object(child,depth:depth+1))
            }
            try set(id,Self.ascii("["+parts.joined(separator:" ")+"]"))
            return "\(id) 0 R"
        case .dictionary:
            var d:CGPDFDictionaryRef?
            guard CGPDFObjectGetValue(value,.dictionary,&d), let d else { throw Failed.invalid }
            let key = identity(d,kind:2)
            if let id = refs[key] { return "\(id) 0 R" }
            let id = try reserve(key)
            try set(id,Self.ascii("<< "+(try dictionary(d,depth:depth+1))+" >>"))
            return "\(id) 0 R"
        case .stream:
            var st:CGPDFStreamRef?
            guard CGPDFObjectGetValue(value,.stream,&st), let st else { throw Failed.invalid }
            return "\(try formRef(st,depth:depth+1)) 0 R"
        @unknown default: throw Failed.invalid
        }
    }

    private func write(_ form:CGPDFStreamRef,rect:CGRect,shown:CGRect,toDisplay:CGAffineTransform) throws -> Data {
        guard let dict = CGPDFStreamGetDictionary(form),
              let box = SeesuQuestionImport.rect(dict,"BBox") else { throw Failed.invalid }
        var subtype:UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dict,"Subtype",&subtype), let subtype, String(cString:subtype) == "Form" else { throw Failed.invalid }
        var matrix = CGAffineTransform.identity
        if let m = SeesuQuestionImport.numbers(dict,"Matrix",count:6) {
            matrix = CGAffineTransform(a:m[0],b:m[1],c:m[2],d:m[3],tx:m[4],ty:m[5])
        }
        let transformed = box.applying(matrix).standardized
        guard transformed.width > 0, transformed.height > 0 else { throw Failed.invalid }
        let mapping = CGAffineTransform(translationX:-transformed.minX,y:-transformed.minY)
            .concatenating(CGAffineTransform(scaleX:rect.width/transformed.width,y:rect.height/transformed.height))
            .concatenating(CGAffineTransform(translationX:rect.minX,y:rect.minY))
            .concatenating(toDisplay)
            .concatenating(CGAffineTransform(translationX:-shown.minX,y:-shown.minY))
        let coefficients = [mapping.a,mapping.b,mapping.c,mapping.d,mapping.tx,mapping.ty]
        guard coefficients.allSatisfy({ $0.isFinite && abs($0)<1e12 }) else { throw Failed.invalid }
        let ref = try formRef(form,depth:0)
        try set(1,Self.ascii("<< /Type /Catalog /Pages 2 0 R >>"))
        try set(2,Self.ascii("<< /Type /Pages /Count 1 /Kids [3 0 R] >>"))
        let w = Self.num(shown.width), h = Self.num(shown.height)
        try set(3,Self.ascii("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(w) \(h)] /Resources << /XObject << /Question \(ref) 0 R >> >> /Contents 4 0 R >>"))
        let cm = coefficients.map(Self.num).joined(separator:" ")
        try set(4,stream(Self.ascii("q 0 0 \(w) \(h) re W n \(cm) cm /Question Do Q\n"),dict:""))
        var out = Self.ascii("%PDF-1.7\n")
        out.append(contentsOf:[37,226,227,207,211,10])
        var offsets:[Int] = []
        for (i,body) in objects.enumerated() {
            guard let body else { throw Failed.invalid }
            offsets.append(out.count)
            out.append(Self.ascii("\(i+1) 0 obj\n")); out.append(body); out.append(Self.ascii("\nendobj\n"))
        }
        let xref = out.count
        out.append(Self.ascii("xref\n0 \(objects.count+1)\n0000000000 65535 f \n"))
        for offset in offsets { out.append(Self.ascii(String(format:"%010lld 00000 n \n",Int64(offset)))) }
        out.append(Self.ascii("trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"))
        return out
    }
}
