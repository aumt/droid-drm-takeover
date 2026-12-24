#!/usr/bin/python3
"""Pretty PySide6/Qt6 power menu for the NX729J Armada DRM session.

Prints one of: exit, reboot, shutdown (or nothing on cancel) to stdout.
"""
import os
import sys
import math
from PySide6.QtCore import Qt, QTimer, QRectF, QPointF, QSize
from PySide6.QtGui import (
    QColor, QFont, QPainter, QPen, QBrush, QLinearGradient,
    QPainterPath, QGuiApplication,
)
from PySide6.QtWidgets import (
    QApplication, QWidget, QFrame, QVBoxLayout, QHBoxLayout, QGridLayout,
    QLabel, QPushButton, QGraphicsDropShadowEffect, QSizePolicy,
)

BATT_DIR = "/sys/class/power_supply/battery"


def read_text(path, default=None):
    try:
        with open(path, "r") as f:
            return f.read().strip()
    except Exception:
        return default


def read_battery():
    cap_s = read_text(os.path.join(BATT_DIR, "capacity"))
    status = read_text(os.path.join(BATT_DIR, "status"), "Unknown")
    temp_s = read_text(os.path.join(BATT_DIR, "temp"))
    usb_online = read_text("/sys/class/power_supply/usb/online", "0") == "1"
    try:
        cap = max(0, min(100, int(cap_s)))
    except Exception:
        cap = None
    try:
        temp = int(temp_s) / 10.0
    except Exception:
        temp = None
    return cap, status, temp, usb_online


def battery_status_text(status, usb_online):
    s = (status or "").lower()
    if s == "charging":
        return "充电中"
    if s == "full":
        return "已充满"
    if s == "not charging":
        return "已接电源"
    if s == "discharging":
        return "使用中"
    return "电池"


def battery_color(cap):
    if cap is None:
        return QColor(150, 160, 175)
    if cap >= 30:
        return QColor(61, 220, 132)
    if cap >= 15:
        return QColor(255, 183, 77)
    return QColor(255, 92, 92)


def font(size, weight=QFont.Weight.Normal, family="Noto Sans CJK SC"):
    f = QFont(family)
    f.setPixelSize(size)
    f.setWeight(weight)
    return f


class BatteryWidget(QWidget):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setFixedHeight(64)
        self.setMinimumWidth(220)
        self.setAttribute(Qt.WA_TransparentForMouseEvents, True)
        self.cap, self.status, self.temp, self.usb_online = read_battery()
        self.timer = QTimer(self)
        self.timer.timeout.connect(self.refresh)
        self.timer.start(5000)

    def refresh(self):
        self.cap, self.status, self.temp, self.usb_online = read_battery()
        self.update()

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        col = battery_color(self.cap)
        w = self.width()
        h = self.height()

        # battery icon (left)
        bx, by, bw, bh = 4, 18, 50, 28
        pen = QPen(QColor(210, 218, 230, 200), 2.4)
        p.setPen(pen)
        p.setBrush(Qt.NoBrush)
        p.drawRoundedRect(QRectF(bx, by, bw, bh), 7, 7)
        # terminal nub
        p.setPen(Qt.NoPen)
        p.setBrush(QColor(210, 218, 230, 200))
        p.drawRoundedRect(QRectF(bx + bw + 3, by + 8, 5, bh - 16), 2, 2)
        # fill
        if self.cap is not None:
            frac = max(0.0, min(1.0, self.cap / 100.0))
            inner_w = max(3.0, (bw - 8) * frac) if self.cap > 0 else 0.0
            if inner_w > 0:
                p.setBrush(col)
                p.drawRoundedRect(QRectF(bx + 4, by + 4, inner_w, bh - 8), 4, 4)
        # percentage
        p.setPen(QColor(245, 247, 251))
        p.setFont(font(25, QFont.Weight.DemiBold))
        pct = "--%" if self.cap is None else "%d%%" % self.cap
        p.drawText(QRectF(72, 2, w - 72, 34), Qt.AlignLeft | Qt.AlignVCenter, pct)
        # status + temp
        sub = battery_status_text(self.status, self.usb_online)
        if self.temp is not None:
            sub += " · %.1f°C" % self.temp
        p.setPen(QColor(154, 163, 178))
        p.setFont(font(13))
        p.drawText(QRectF(72, 34, w - 72, 24), Qt.AlignLeft | Qt.AlignVCenter, sub)
        p.end()


class ActionButton(QPushButton):
    def __init__(self, tag, title, subtitle, accent, icon_kind, parent=None):
        super().__init__(parent)
        self.tag = tag
        self.title = title
        self.subtitle = subtitle
        self.accent = QColor(accent)
        self.icon_kind = icon_kind
        self.setCursor(Qt.PointingHandCursor)
        self.setFocusPolicy(Qt.StrongFocus)
        self.setMinimumHeight(138)
        self.setMinimumWidth(300)
        self.setSizePolicy(QSizePolicy.Expanding, QSizePolicy.Fixed)
        self.setFlat(True)
        self.setStyleSheet("border: none; background: transparent;")

    def enterEvent(self, event):
        self.update()
        super().enterEvent(event)

    def leaveEvent(self, event):
        self.update()
        super().leaveEvent(event)

    def mousePressEvent(self, event):
        super().mousePressEvent(event)
        self.update()

    def mouseReleaseEvent(self, event):
        super().mouseReleaseEvent(event)
        self.update()

    def focusInEvent(self, event):
        self.update()
        super().focusInEvent(event)

    def focusOutEvent(self, event):
        self.update()
        super().focusOutEvent(event)

    def paintEvent(self, event):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing, True)
        r = QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5)
        hover = self.underMouse()
        down = self.isDown()
        focus = self.hasFocus()
        if down:
            bg = QColor(255, 255, 255, 44)
            border = QColor(255, 255, 255, 64)
        elif hover:
            bg = QColor(255, 255, 255, 28)
            border = QColor(255, 255, 255, 48)
        elif focus:
            bg = QColor(255, 255, 255, 22)
            border = QColor(255, 255, 255, 44)
        else:
            bg = QColor(255, 255, 255, 14)
            border = QColor(255, 255, 255, 24)
        p.setPen(QPen(border, 1.2))
        p.setBrush(bg)
        p.drawRoundedRect(r, 18, 18)

        # 田字形 tile: centered accent icon + title + subtitle
        isz = 52
        w = self.width()
        ix, iy = (w - isz) / 2.0, 16
        grad = QLinearGradient(ix, iy, ix + isz, iy + isz)
        c1 = QColor(self.accent)
        c1.setAlpha(255)
        c2 = QColor(self.accent).darker(135)
        grad.setColorAt(0.0, c1)
        grad.setColorAt(1.0, c2)
        p.setPen(Qt.NoPen)
        p.setBrush(QBrush(grad))
        p.drawRoundedRect(QRectF(ix, iy, isz, isz), 15, 15)

        # glyph inside icon tile
        p.setPen(QPen(QColor(255, 255, 255, 245), 3.2, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
        p.setBrush(Qt.NoBrush)
        cx, cy = w / 2.0, iy + isz / 2.0
        if self.icon_kind == "exit":
            # door + arrow right
            p.drawRoundedRect(QRectF(cx - 14, cy - 12, 16, 24), 3, 3)
            p.drawLine(QPointF(cx - 5, cy), QPointF(cx + 14, cy))
            p.drawLine(QPointF(cx + 7, cy - 6.5), QPointF(cx + 14, cy))
            p.drawLine(QPointF(cx + 7, cy + 6.5), QPointF(cx + 14, cy))
        elif self.icon_kind == "logout":
            # person bust (logout current session)
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(255, 255, 255, 245))
            p.drawEllipse(QPointF(cx, cy - 7), 6.2, 6.2)
            p.setBrush(Qt.NoBrush)
            p.setPen(QPen(QColor(255, 255, 255, 245), 3.2, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
            p.drawArc(QRectF(cx - 12, cy + 2, 24, 24), 15 * 16, 150 * 16)
        elif self.icon_kind == "reboot":
            rect = QRectF(cx - 12, cy - 12, 24, 24)
            p.drawArc(rect, 65 * 16, 290 * 16)
            ang = math.radians(65)
            ax = cx + 12 * math.cos(ang)
            ay = cy - 12 * math.sin(ang)
            p.drawLine(QPointF(ax, ay), QPointF(ax + 2, ay - 8))
            p.drawLine(QPointF(ax, ay), QPointF(ax + 8, ay - 1))
        else:  # shutdown
            rect = QRectF(cx - 12, cy - 12, 24, 24)
            p.drawArc(rect, 130 * 16, 280 * 16)
            p.drawLine(QPointF(cx, cy - 15), QPointF(cx, cy - 1))

        # title/subtitle centered
        p.setPen(QColor(245, 247, 251))
        p.setFont(font(18, QFont.Weight.DemiBold))
        p.drawText(QRectF(8, 80, w - 16, 26), Qt.AlignHCenter | Qt.AlignVCenter, self.title)
        p.setPen(QColor(154, 163, 178))
        p.setFont(font(12))
        p.drawText(QRectF(8, 106, w - 16, 22), Qt.AlignHCenter | Qt.AlignVCenter, self.subtitle)
        p.end()


class CardFrame(QFrame):
    def mousePressEvent(self, event):
        event.accept()


class PowerMenu(QWidget):
    def __init__(self):
        super().__init__()
        self.choice = None
        self.setWindowFlags(Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint)
        self.setAttribute(Qt.WA_TranslucentBackground, True)
        self.setFocusPolicy(Qt.StrongFocus)

        root = QVBoxLayout(self)
        root.setContentsMargins(24, 24, 24, 24)
        root.addStretch(1)

        row = QHBoxLayout()
        row.addStretch(1)
        self.card = CardFrame(self)
        self.card.setObjectName("card")
        self.card.setMaximumWidth(820)
        self.card.setMinimumWidth(720)
        self.card.setStyleSheet("""
            QFrame#card {
                background-color: qlineargradient(x1:0, y1:0, x2:0, y2:1,
                    stop:0 rgba(31, 34, 46, 247),
                    stop:1 rgba(17, 19, 27, 250));
                border: 1px solid rgba(255, 255, 255, 30);
                border-radius: 30px;
            }
            QLabel { background: transparent; color: #f5f7fb; }
            QPushButton#cancel {
                background-color: rgba(255, 255, 255, 14);
                border: 1px solid rgba(255, 255, 255, 30);
                border-radius: 14px;
                color: #e8ecf4;
                padding: 10px 22px;
            }
            QPushButton#cancel:hover { background-color: rgba(255, 255, 255, 26); }
            QPushButton#cancel:pressed { background-color: rgba(255, 255, 255, 40); }
        """)
        shadow = QGraphicsDropShadowEffect(self.card)
        shadow.setBlurRadius(70)
        shadow.setColor(QColor(0, 0, 0, 180))
        shadow.setOffset(0, 14)
        self.card.setGraphicsEffect(shadow)

        cl = QVBoxLayout(self.card)
        cl.setContentsMargins(36, 30, 36, 24)
        cl.setSpacing(16)

        # header: title + battery
        header = QHBoxLayout()
        header.setSpacing(18)
        title_col = QVBoxLayout()
        title_col.setSpacing(2)
        title = QLabel("电源菜单")
        title.setFont(font(30, QFont.Weight.Bold))
        sub = QLabel("选择要执行的操作")
        sub.setFont(font(14))
        sub.setStyleSheet("color: #9aa3b2;")
        title_col.addWidget(title)
        title_col.addWidget(sub)
        header.addLayout(title_col)
        header.addStretch(1)
        self.battery = BatteryWidget(self.card)
        header.addWidget(self.battery, 0, Qt.AlignVCenter)
        cl.addLayout(header)

        divider = QFrame(self.card)
        divider.setFixedHeight(1)
        divider.setStyleSheet("background-color: rgba(255,255,255,24); border: none;")
        cl.addWidget(divider)

        # actions: 2x2 grid (田字形)
        self.buttons = []
        specs = [
            ("exit", "退出 DRM", "返回 Android 系统", "#3ddc84", "exit"),
            ("logout", "注销", "重新登录桌面会话", "#f2b84b", "logout"),
            ("reboot", "重启", "重新启动设备", "#4da3ff", "reboot"),
            ("shutdown", "关机", "关闭设备电源", "#ff5c5c", "shutdown"),
        ]
        grid = QGridLayout()
        grid.setHorizontalSpacing(14)
        grid.setVerticalSpacing(14)
        for idx, (tag, t, s, c, kind) in enumerate(specs):
            b = ActionButton(tag, t, s, c, kind, self.card)
            b.clicked.connect(lambda checked=False, tag=tag: self.finish(tag))
            grid.addWidget(b, idx // 2, idx % 2)
            self.buttons.append(b)
        cl.addLayout(grid)

        # footer
        footer = QHBoxLayout()
        hint = QLabel("Esc 或点击空白处取消")
        hint.setFont(font(13))
        hint.setStyleSheet("color: #7f8898;")
        footer.addWidget(hint)
        footer.addStretch(1)
        cancel = QPushButton("取消", self.card)
        cancel.setObjectName("cancel")
        cancel.setFont(font(15, QFont.Weight.DemiBold))
        cancel.setCursor(Qt.PointingHandCursor)
        cancel.setFixedSize(120, 46)
        cancel.clicked.connect(self.cancel)
        footer.addWidget(cancel)
        cl.addSpacing(2)
        cl.addLayout(footer)

        row.addWidget(self.card, 0, Qt.AlignVCenter)
        row.addStretch(1)
        root.addLayout(row)
        root.addStretch(1)

    def finish(self, choice):
        self.choice = choice
        self.close()
        QApplication.instance().quit()

    def cancel(self):
        self.finish(None)

    def paintEvent(self, event):
        p = QPainter(self)
        p.fillRect(self.rect(), QColor(4, 6, 11, 168))
        p.end()

    def mousePressEvent(self, event):
        # click on backdrop closes; clicks on card are accepted by CardFrame
        self.cancel()

    def keyPressEvent(self, event):
        if event.key() == Qt.Key_Escape:
            self.cancel()
            return
        if event.key() in (Qt.Key_Down, Qt.Key_Tab):
            self.focusNextChild()
            return
        if event.key() in (Qt.Key_Up, Qt.Key_Backtab):
            self.focusPreviousChild()
            return
        super().keyPressEvent(event)

    def showEvent(self, event):
        super().showEvent(event)
        if self.buttons:
            self.buttons[0].setFocus()


def main():
    app = QApplication(sys.argv)
    app.setApplicationName("NX Power Menu")
    app.setFont(font(14))
    menu = PowerMenu()
    menu.showFullScreen()
    menu.raise_()
    menu.activateWindow()
    app.exec()
    if menu.choice:
        print(menu.choice, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
