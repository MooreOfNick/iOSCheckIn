import Foundation

// Plain test runner for the Core files (no Xcode test target needed): ./Tests/run.sh
var failures = 0
var count = 0
func check(_ cond: @autoclosure () -> Bool, _ msg: String, line: Int = #line) {
    count += 1
    if !cond() { failures += 1; print("FAIL line \(line): \(msg)") }
}

// MARK: formatting
check(Fmt.phone("17635551234") == "763-555-1234", "phone 11 digits")
check(Fmt.phone("+1 (763) 555-1234") == "763-555-1234", "phone punctuation")
check(Fmt.id("35 123456 789012 3") == "351234567890123", "imei spaces")
check(Fmt.ecid("0x001A2B") == "1A2B", "ecid 0x + zeros")
check(Fmt.ecid(UInt64(0x1A2B3C4D5E6F)) == "1A2B3C4D5E6F", "ecid from number")
check(Fmt.udid("00008030001A2B3C4D5E6F70") == "00008030-001A2B3C4D5E6F70", "udid dash added")
check(Fmt.udidKey("00008030-001a2b3c4d5e6f70") == "00008030001A2B3C4D5E6F70", "udid key")
check(Fmt.looksLikeUDID("00008030-001A2B3C4D5E6F70") && !Fmt.looksLikeUDID("F2LXK1ABCD12"), "udid detection")
check(DeviceNames.name("iPhone14,5") == "iPhone 13" && DeviceNames.name("iPad99,1") == "iPad99,1", "names")

// MARK: recovery-mode string
let rec = "SDOM:01 CPID:8110 CPRV:11 CPFM:03 SCEP:01 BDID:0C ECID:001A2B3C4D5E6F70 IBFL:3C SRNM:[f2lxk1abcd12] IMEI:[351234567890123]"
let rf = IBoot.facts(rec)
check(rf.serial == "F2LXK1ABCD12", "SRNM -> serial")
check(rf.imei == "351234567890123", "IMEI")
check(rf.ecid == "1A2B3C4D5E6F70", "ECID")
check(USBMode.from(productID: 0x1281, serial: rec) == .recovery, "recovery pid")
let dfu = "CPID:8110 CPRV:11 CPFM:03 SCEP:01 BDID:0C ECID:001A2B3C4D5E6F70 IBFL:3C SRTG:[iBoot-1234]"
check(USBMode.from(productID: 0x1227, serial: dfu) == .dfu, "dfu pid")
check(IBoot.facts(dfu).serial == "", "dfu no serial")
check(USBMode.from(productID: 0x12A8, serial: "00008110001A2B3C4D5E6F70") == .normal, "normal iPhone")
check(USBMode.from(productID: 0x8104, serial: "") == nil, "not an iOS device")

// MARK: merging
var c = CheckIn()
var lock = DeviceFacts(); lock.udid = "00008110001A2B3C4D5E6F70"; lock.ecid = "1A2B3C4D5E6F70"; lock.productType = "iPhone14,5"; lock.osVersion = "26.7"
c.merge(lock, source: "Device")
check(!c.isComplete && c.missing == ["serial", "IMEI"], "locked device is incomplete")
check(c.displayModel == "iPhone 13", "model name")
c.merge(rf, source: "Recovery mode")
check(c.isComplete, "complete after recovery")
check(c.sources == ["Device", "Recovery mode"], "sources")
var jamf = DeviceFacts(); jamf.serial = "F2LXK1ABCD12"; jamf.imei = "35 123456 789012 3"; jamf.imei2 = "351234567890999"
jamf.phone = "17635551234"; jamf.iccid = "8901410321234567890"; jamf.model = "iPhone 13"
c.merge(jamf, source: "Jamf")
check(c.imei == "351234567890123" && c.imei2 == "351234567890999", "second IMEI goes to slot 2, no dup")
check(c.phone == "763-555-1234" && c.notes.isEmpty, "phone filled, no conflicts: \(c.notes)")
var j2 = DeviceFacts(); j2.iccid = "89014103212345678901"
c.merge(j2, source: "Jamf")
check(c.iccid == "89014103212345678901" && c.iccid2 == "", "19 vs 20 digit ICCID is one SIM")
var bad = DeviceFacts(); bad.serial = "OTHER1234567"
c.merge(bad, source: "Typed in")
check(c.serial == "F2LXK1ABCD12" && c.notes.contains("Serial: Typed in says OTHER1234567"), "serial conflict noted")
var ipad = CheckIn(); var wf = DeviceFacts(); wf.productType = "iPad13,18"; wf.serial = "ABC"; wf.cellular = false
ipad.merge(wf, source: "Device")
check(ipad.isComplete, "wifi iPad needs no IMEI")

// MARK: cfgutil JSON
let cj = #"{"Command":"get","Output":{"0x1A2B3C4D5E6F70":{"serialNumber":"F2LXK1ABCD12","IMEI":"35 123456 789012 3","phoneNumber":"+1 (763) 555-1234","isSupervised":true,"ICCID":{"Error":"x"}}},"Type":"CommandOutput"}"#
let cf = Configurator.facts(fromJSON: cj, ecid: "1A2B3C4D5E6F70")
check(cf.serial == "F2LXK1ABCD12" && cf.imei == "35 123456 789012 3" && cf.supervised == true && cf.iccid == "", "cfgutil parse")
check(Configurator.facts(fromJSON: "garbage", ecid: "1").isEmpty, "cfgutil garbage")
// real shape seen on an iPad: errors live inside Output
let real = #"{"Command":"get","Output":{"0x1A2B3C4D5E6F70":{"serialNumber":"TESTIPAD01","isSupervised":true,"IMEI":"350000000000201"},"Errors":{"0x1A2B3C4D5E6F70":{"phoneNumber":{"Message":"The value is missing."}}}},"Type":"CommandOutput"}"#
let rf2 = Configurator.facts(fromJSON: real, ecid: "1A2B3C4D5E6F70")
check(rf2.serial == "TESTIPAD01" && rf2.imei == "350000000000201" && rf2.supervised == true && rf2.phone == "", "cfgutil real shape")
check(Configurator.facts(fromJSON: real, ecid: "FFFF").serial == "TESTIPAD01", "single device despite Errors entry")
var sup = CheckIn(); var lockedF = DeviceFacts(); lockedF.supervised = false
sup.merge(lockedF, source: "Apple Configurator"); var unl = DeviceFacts(); unl.supervised = true
sup.merge(unl, source: "Apple Configurator")
check(sup.supervised == true, "supervised: later yes wins over locked no")

// MARK: Jamf record
let jd: [String: Any] = ["id": "16", "serialNumber": "F2", "udid": "U", "name": "n", "osVersion": "26",
    "location": ["realName": "Test User"],
    "ios": ["model": "iPhone 12", "modelIdentifier": "iPhone13,2", "supervised": true,
            "security": ["activationLockEnabled": true],
            "network": ["imei": "35 1", "iccid": "8901 2345 6789 0123 456", "phoneNumber": "17635551234"],
            "serviceSubscriptions": [["imei": "35 2", "iccid": "89012345678901234567", "phoneNumber": NSNull()],
                                     ["imei": "35 1", "iccid": "8901 2345 6789 0123 456", "phoneNumber": "17635551234"]]]]
let jf = Jamf.facts(jd)
check(jf.imei == "351" && jf.imei2 == "352" && jf.phone == "763-555-1234" && jf.phone2 == "", "jamf ids \(jf)")
check(jf.activationLock == "ON" && jf.jamfID == "16" && jf.assignedUser == "Test User", "jamf other")

// MARK: export
var e = CheckIn(); e.serial = "S1"; e.imei = "351234567890123"; e.notes = "has, comma"; e.deviceName = "=cmd"
let csv = Exporter.csv([e])
check(csv.contains("\"has, comma\"") && csv.contains("'=cmd"), "csv quoting + formula guard")
check(Exporter.column(0) == "A" && Exporter.column(25) == "Z" && Exporter.column(26) == "AA", "columns")
check(Exporter.xml("a<b>&\u{01}") == "a&lt;b&gt;&amp;", "xml escape")
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp") .appendingPathComponent("test.xlsx")
do { try Exporter.writeXLSX([e, c], to: out); check(FileManager.default.fileExists(atPath: out.path), "xlsx written") }
catch { check(false, "xlsx error \(error)") }

// MARK: usbmux + lockdown against the fake server (path given as 2nd argument)
if CommandLine.arguments.count > 2 {
    UsbmuxConnection.socketPath = CommandLine.arguments[2]
    do {
        let devs = try Usbmux.listDevices()
        check(devs.count == 1 && devs[0].deviceID == 7, "list devices (wifi one skipped): \(devs)")
        let (f, raw) = try Lockdown.read(udid: "00008110001A2B3C4D5E6F70")
        check(f.productType == "iPhone14,5" && f.ecid == "1A2B3C4D5E6F70" && f.cellular == true, "lockdown facts \(f)")
        check(f.serial == "" && raw["SerialNumber"] == nil, "serial withheld when unpaired")
        check(f.udid == "00008110-001A2B3C4D5E6F70", "udid from device")
        try Lockdown.enterRecovery(udid: "00008110-001A2B3C4D5E6F70")
        check(true, "enter recovery")
        do { _ = try Usbmux.find(udid: "FFFF", waitUpTo: 0.6); check(false, "unknown device should fail") }
        catch { check(true, "") }
    } catch {
        check(false, "usbmux error: \(error)")
    }
}

// MARK: tolerant decoding (old/partial files must still load)
let partial = #"[{"id":"6F1D2A50-0000-4000-8000-000000000002","checkedInAt":"2026-12-10T12:00:00Z","serial":"ABC","carrierDone":true}]"#
let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
if let got = try? dec.decode([CheckIn].self, from: Data(partial.utf8)) {
    check(got.count == 1 && got[0].serial == "ABC" && got[0].carrierDone && got[0].imei == "" && got[0].cellular == nil, "partial record")
} else { check(false, "partial record failed to decode") }
let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
if let data = try? enc.encode([c]), let back = try? dec.decode([CheckIn].self, from: data) {
    check(back[0].serial == c.serial && back[0].imei2 == c.imei2 && back[0].sources == c.sources && back[0].notes == c.notes, "round trip")
} else { check(false, "round trip failed") }

// MARK: ABM (JWT, key formats, record parsing)
let env = ProcessInfo.processInfo.environment
for (label, path) in [("PKCS#8", env["ABM_TEST_PKCS8"]), ("SEC1", env["ABM_TEST_SEC1"])] {
    guard let path, let pem = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
    do {
        let abm = try ABM(clientID: "BUSINESSAPI.test-client", keyID: "test-key-id", privateKeyPEM: pem)
        let jwt = try abm.clientAssertion(now: Date(timeIntervalSince1970: 1_800_000_000))
        let parts = jwt.split(separator: ".").map(String.init)
        check(parts.count == 3, "\(label): JWT has 3 parts")
        func b64(_ s: String) -> Data { var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); while t.count % 4 != 0 { t += "=" }; return Data(base64Encoded: t)! }
        let h = try JSONSerialization.jsonObject(with: b64(parts[0])) as! [String: Any]
        let pl = try JSONSerialization.jsonObject(with: b64(parts[1])) as! [String: Any]
        check(h["alg"] as? String == "ES256" && h["kid"] as? String == "test-key-id", "\(label): header")
        check(pl["sub"] as? String == "BUSINESSAPI.test-client" && pl["iss"] as? String == "BUSINESSAPI.test-client"
              && pl["aud"] as? String == ABM.audience && pl["iat"] as? Int == 1_800_000_000 && pl["exp"] as? Int == 1_800_000_900, "\(label): claims")
        check(b64(parts[2]).count == 64, "\(label): raw r||s signature")
        if let out = env["JWT_OUT"] { try? (jwt + "\n").write(toFile: out + "-" + label.replacingOccurrences(of: "#", with: ""), atomically: true, encoding: .utf8) }
    } catch { check(false, "\(label) key failed: \(error)") }
}
do { _ = try ABM(clientID: "x", keyID: "x", privateKeyPEM: "not a key"); check(false, "bad key accepted") } catch { check(true, "") }
let abmDev: [String: Any] = ["id": "TESTPH0NE1", "type": "orgDevices", "attributes": [
    "serialNumber": "TESTPH0NE1", "deviceModel": "iPhone 16e", "status": "ASSIGNED",
    "imei": ["350000000000101", "350000000000102"], "meid": ["35000000000010"]]]
let af = ABM.facts(abmDev)
check(af.serial == "TESTPH0NE1" && af.model == "iPhone 16e" && af.imei == "350000000000101" && af.imei2 == "350000000000102"
      && af.abmStatus == "ASSIGNED" && af.inABM == true && af.cellular == true, "abm facts \(af)")
let wifiDev: [String: Any] = ["id": "TESTIPAD01", "attributes": ["serialNumber": "testipad01", "deviceModel": "iPad (10th generation)", "status": "UNASSIGNED"]]
let wf2 = ABM.facts(wifiDev)
check(wf2.serial == "TESTIPAD01" && wf2.imei == "" && wf2.cellular == nil, "abm wifi device")
// ABM fills the IMEI that recovery mode left out
var rec16e = CheckIn(); var recov = DeviceFacts(); recov.serial = "TESTPH0NE1"; recov.ecid = "A1B2C3D4E5F60"; recov.productType = "iPhone17,5"
rec16e.merge(recov, source: "Recovery mode")
check(!rec16e.isComplete, "16e incomplete after recovery")
rec16e.merge(af, source: "Apple Business Manager")
check(rec16e.isComplete && rec16e.inABM == true && rec16e.abmStatus == "ASSIGNED" && rec16e.notes.isEmpty, "16e complete after ABM: \(rec16e.notes)")
var gone = DeviceFacts(); gone.inABM = false
rec16e.merge(gone, source: "x"); check(rec16e.inABM == false && rec16e.abmServer == "", "not in ABM any more")

// MARK: Jamf URL + Keychain
check(Jamf.normalize(" yourco.jamfcloud.com/ ") == "https://yourco.jamfcloud.com", "jamf url normalize")
check(Jamf.normalize("https://x.example.com:8443/") == "https://x.example.com:8443", "jamf url with port")
Keychain.service = "Device Check-In TEST \(UUID().uuidString.prefix(8))"
check(!Keychain.has("t") && Keychain.get("t") == nil, "keychain empty")
check(Keychain.set("t", "s3cret-✓"), "keychain set")
check(Keychain.has("t") && Keychain.get("t") == "s3cret-✓", "keychain get")
check(Keychain.set("t", "changed") && Keychain.get("t") == "changed", "keychain update")
Keychain.delete("t"); check(!Keychain.has("t"), "keychain delete")
check(HTTP.form([("a b", "x&y=z+")]) == Data("a%20b=x%26y%3Dz%2B".utf8), "form encoding")

print("\(count - failures)/\(count) checks passed")
exit(failures == 0 ? 0 : 1)
