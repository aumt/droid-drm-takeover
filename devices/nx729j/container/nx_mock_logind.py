#!/usr/bin/env python3
# Minimal mock org.freedesktop.login1 on a private system bus so KWin's LogindSession works
# in the seatless container and TakeDevice hands out /dev/dri fds opened by root (with SET_MASTER).
import os
import sys
import fcntl
import dbus
import dbus.service
import dbus.mainloop.glib
from gi.repository import GLib

ADDR = sys.argv[1] if len(sys.argv) > 1 else "unix:path=/run/nx-sysbus.sock"
SESS = "/org/freedesktop/login1/session/c1"
SEAT = "/org/freedesktop/login1/seat/seat0"
DRM_IOCTL_SET_MASTER = 0x641e

dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.bus.BusConnection(ADDR)
name = dbus.service.BusName("org.freedesktop.login1", bus)

def dev_path(major, minor):
    if major == 226:
        if minor == 0:
            return "/dev/dri/card0"
        if minor >= 128:
            return "/dev/dri/renderD%d" % minor
    if major == 13:
        return "/dev/input/event%d" % (minor - 64)
    if major == 10 and minor == 223:
        return "/dev/uinput"
    if major == 10 and minor == 239:
        return "/dev/uhid"
    return None

class Manager(dbus.service.Object):
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Manager", in_signature="s", out_signature="o")
    def GetSession(self, sid):
        return dbus.ObjectPath(SESS)
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Manager", in_signature="u", out_signature="o")
    def GetSessionByPID(self, pid):
        return dbus.ObjectPath(SESS)
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Manager", in_signature="s", out_signature="o")
    def GetSeat(self, sid):
        return dbus.ObjectPath(SEAT)

class Session(dbus.service.Object):
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="", out_signature="")
    def Activate(self):
        return
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="b", out_signature="")
    def TakeControl(self, force):
        return
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="", out_signature="")
    def ReleaseControl(self):
        return
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="uu", out_signature="h")
    def TakeDevice(self, major, minor):
        p = dev_path(int(major), int(minor))
        sys.stderr.write("TakeDevice %s:%s -> %s\n" % (major, minor, p)); sys.stderr.flush()
        if not p:
            raise dbus.exceptions.DBusException("no device mapping for %u:%u" % (major, minor))
        fd = os.open(p, os.O_RDWR | os.O_CLOEXEC)
        if major == 226:
            try:
                fcntl.ioctl(fd, DRM_IOCTL_SET_MASTER, 0)
                sys.stderr.write("  SET_MASTER ok on %s\n" % p)
            except OSError as e:
                sys.stderr.write("  SET_MASTER failed on %s: %s\n" % (p, e))
            sys.stderr.flush()
        return dbus.types.UnixFd(fd)
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="uu", out_signature="")
    def ReleaseDevice(self, major, minor):
        return
    @dbus.service.method(dbus_interface="org.freedesktop.login1.Session", in_signature="uu", out_signature="")
    def PauseDeviceComplete(self, major, minor):
        return
    @dbus.service.signal(dbus_interface="org.freedesktop.login1.Session", signature="uus")
    def PauseDevice(self, major, minor, typ):
        return
    @dbus.service.signal(dbus_interface="org.freedesktop.login1.Session", signature="uuh")
    def ResumeDevice(self, major, minor, fd):
        return
    @dbus.service.method(dbus_interface="org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, iface, prop):
        sys.stderr.write("Props.Get %s %s\n" % (iface, prop)); sys.stderr.flush()
        if prop == "Active":
            return dbus.Boolean(True)
        if prop == "VTNr":
            return dbus.UInt32(0)
        if prop == "Seat":
            return dbus.Struct((dbus.String("seat0"), dbus.ObjectPath(SEAT)), signature="so")
        if prop == "Id":
            return dbus.String("c1")
        if prop == "Type":
            return dbus.String("wayland")
        if prop == "Class":
            return dbus.String("user")
        return dbus.String("")
    @dbus.service.method(dbus_interface="org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        return {
            "Active": dbus.Boolean(True),
            "VTNr": dbus.UInt32(0),
            "Seat": dbus.Struct((dbus.String("seat0"), dbus.ObjectPath(SEAT)), signature="so"),
        }

Manager(bus, "/org/freedesktop/login1")
Session(bus, SESS)
sys.stderr.write("mock logind ready on %s\n" % ADDR); sys.stderr.flush()
GLib.MainLoop().run()
