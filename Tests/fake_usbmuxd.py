"""A stand-in for macOS's usbmuxd + a locked iPhone's lockdownd, for testing the app's protocol code.

Usage: python3 fake_usbmuxd.py <socket path>   (serves until killed; logs requests to stdout)
Speaks the real wire formats: usbmuxd = 16-byte little-endian header + XML plist;
after Connect, lockdownd = 4-byte big-endian length + XML plist.
"""
import os
import plistlib
import socket
import struct
import sys
import threading

UDID = "00008110-001A2B3C4D5E6F70"
# What an unpaired, locked device answers (no SerialNumber / IMEI)
UNPAIRED = {
    "UniqueDeviceID": UDID, "UniqueChipID": 0x1A2B3C4D5E6F70, "ProductType": "iPhone14,5",
    "ProductVersion": "26.7.3", "DeviceName": "iPhone", "DeviceClass": "iPhone",
    "TelephonyCapability": True, "BuildVersion": "23H100",
}


def recv_exact(conn, n):
    buf = b""
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise EOFError
        buf += chunk
    return buf


def mux_send(conn, obj, tag):
    body = plistlib.dumps(obj, fmt=plistlib.FMT_XML)
    conn.sendall(struct.pack("<IIII", 16 + len(body), 1, 8, tag) + body)


def lockdown(conn):
    while True:
        try:
            (n,) = struct.unpack(">I", recv_exact(conn, 4))
        except EOFError:
            return
        req = plistlib.loads(recv_exact(conn, n))
        print("lockdown", req, flush=True)
        assert req.get("Label") == "DeviceCheckIn"
        r = req.get("Request")
        if r == "GetValue" and "Key" not in req:
            resp = {"Request": "GetValue", "Value": UNPAIRED}
        elif r == "GetValue":
            k = req["Key"]
            resp = {"Request": "GetValue", "Key": k, "Value": UNPAIRED[k]} if k in UNPAIRED else \
                   {"Request": "GetValue", "Key": k, "Error": "MissingValue"}
        elif r == "EnterRecovery":
            resp = {"Request": "EnterRecovery"}
        else:
            resp = {"Request": r, "Error": "InvalidRequest"}
        body = plistlib.dumps(resp, fmt=plistlib.FMT_XML)
        conn.sendall(struct.pack(">I", len(body)) + body)


def handle(conn):
    try:
        length, version, mtype, tag = struct.unpack("<IIII", recv_exact(conn, 16))
        assert version == 1 and mtype == 8, (version, mtype)
        msg = plistlib.loads(recv_exact(conn, length - 16))
        print("mux", msg, flush=True)
        if msg["MessageType"] == "ListDevices":
            mux_send(conn, {"DeviceList": [
                {"DeviceID": 7, "MessageType": "Attached",
                 "Properties": {"ConnectionType": "USB", "DeviceID": 7, "SerialNumber": UDID, "LocationID": 1}},
                {"DeviceID": 9, "MessageType": "Attached",
                 "Properties": {"ConnectionType": "Network", "DeviceID": 9, "SerialNumber": "WIFI"}},
            ]}, tag)
        elif msg["MessageType"] == "Connect":
            port = socket.ntohs(msg["PortNumber"])
            ok = msg["DeviceID"] == 7 and port == 62078
            mux_send(conn, {"MessageType": "Result", "Number": 0 if ok else 3}, tag)
            if ok:
                lockdown(conn)
    except EOFError:
        pass
    finally:
        conn.close()


def main():
    path = sys.argv[1]
    if os.path.exists(path):
        os.unlink(path)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.bind(path)
    s.listen(8)
    while True:
        c, _ = s.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()


if __name__ == "__main__":
    main()
