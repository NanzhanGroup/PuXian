#!/usr/bin/env python3
# ============================================================
# imap955_server.py —— 缺陷 955（M457）E1 判据用的**假 IMAP 服务端**
# ------------------------------------------------------------
# 为什么要它：TLS 能力**不能靠读代码证明**。只有「服务端强制 TLS 后客户端仍能
#   登录/取信」才算真接入了 TLS；否则一个什么都没做的实现也能对着宽容服务端跑绿。
#
# 模式：
#   plain           —— 全程明文，欢迎行**不广告** STARTTLS（0.2.0 的行为基线）
#   starttls        —— 欢迎行广告 STARTTLS；收到 STARTTLS 后在同一连接上升级 TLS；
#                      升级前若收到 LOGIN 记 plaintext_login=true（负控证据）
#   starttls-deny   —— 广告 STARTTLS，但收到 STARTTLS 回 NO（证明客户端「广告了却升不上
#                      去」时报错而不是退回明文）
#   implicit        —— 接受连接即 TLS（993 风格）
#
# 记录（--out JSON）：
#   mode / tls / tls_version / upgraded / cap_after_tls / logins /
#   plaintext_login / fetch_bytes / greeting
#   ⇒ 门据此断言「确实升级过 TLS」「升级后重新 CAPABILITY」「明文阶段没有 LOGIN」
#
# 用法：imap955_server.py --port 0 --mode starttls --cert c.pem --key k.pem --out r.json
# 退出：连接结束（LOGOUT / 对端关闭）即写 --out 并退 0；握手失败也写 --out（tls=false）。
# ============================================================
import argparse
import json
import socket
import ssl
import sys

REC = {
    "mode": None,
    "tls": False,
    "tls_version": "",
    "upgraded": False,
    "cap_after_tls": False,
    "logins": 0,
    "plaintext_login": False,
    "fetch_bytes": 0,
    "greeting": "",
}

BODY = "Subject: hello\r\n\r\n普惠 普贤 (puxian) over TLS\r\n".encode("utf-8")


def log(*a):
    print("[imap955]", *a, flush=True)


def make_ctx(cert, key):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    c.load_cert_chain(cert, key)
    return c


def note_tls(conn):
    REC["tls"] = True
    try:
        REC["tls_version"] = conn.version() or ""
    except Exception:
        pass


def serve_one(conn, mode, ctx):
    f = None
    try:
        if mode == "implicit":
            conn = ctx.wrap_socket(conn, server_side=True)
            note_tls(conn)
            greet = "* OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] mock secure ready"
        elif mode == "starttls":
            greet = "* OK [CAPABILITY IMAP4rev1 STARTTLS AUTH=PLAIN] mock ready"
        elif mode == "starttls-deny":
            greet = "* OK [CAPABILITY IMAP4rev1 STARTTLS AUTH=PLAIN] mock (deny) ready"
        else:
            greet = "* OK [CAPABILITY IMAP4rev1 AUTH=PLAIN] mock ready"
        REC["greeting"] = greet
        conn.sendall((greet + "\r\n").encode())
        f = conn.makefile("rb")

        while True:
            line = f.readline()
            if not line:
                break
            txt = line.decode("utf-8", "replace").strip()
            if not txt:
                continue
            parts = txt.split(" ", 2)
            tag = parts[0]
            cmd = parts[1].upper() if len(parts) > 1 else ""
            rest = parts[2] if len(parts) > 2 else ""

            if cmd == "CAPABILITY":
                if REC["tls"]:
                    REC["cap_after_tls"] = True
                    caps = "IMAP4rev1 AUTH=PLAIN"
                elif mode in ("starttls", "starttls-deny"):
                    caps = "IMAP4rev1 STARTTLS AUTH=PLAIN"
                else:
                    caps = "IMAP4rev1 AUTH=PLAIN"
                conn.sendall(("* CAPABILITY " + caps + "\r\n" + tag + " OK CAPABILITY done\r\n").encode())
            elif cmd == "STARTTLS":
                if mode == "starttls":
                    conn.sendall((tag + " OK begin TLS\r\n").encode())
                    f.close()
                    f = None
                    conn = ctx.wrap_socket(conn, server_side=True)
                    note_tls(conn)
                    REC["upgraded"] = True
                    f = conn.makefile("rb")
                else:
                    conn.sendall((tag + " NO STARTTLS disabled\r\n").encode())
            elif cmd == "LOGIN":
                REC["logins"] += 1
                if not REC["tls"]:
                    REC["plaintext_login"] = True
                conn.sendall((tag + " OK LOGIN completed\r\n").encode())
            elif cmd == "LIST":
                conn.sendall((
                    '* LIST (\\HasNoChildren) "/" "INBOX"\r\n'
                    '* LIST (\\HasNoChildren) "/" "Sent"\r\n'
                    '* LIST (\\HasNoChildren) "/" "Trash"\r\n'
                    + tag + " OK LIST done\r\n").encode())
            elif cmd == "SELECT" or cmd == "EXAMINE":
                conn.sendall(("* 2 EXISTS\r\n* 0 RECENT\r\n" + tag + " OK [READ-WRITE] done\r\n").encode())
            elif cmd == "FETCH":
                REC["fetch_bytes"] = len(BODY)
                head = ("* 1 FETCH (BODY[] {%d}\r\n" % len(BODY)).encode()
                tail = (")\r\n" + tag + " OK FETCH done\r\n").encode()
                conn.sendall(head + BODY + tail)
            elif cmd == "NOOP":
                conn.sendall((tag + " OK NOOP done\r\n").encode())
            elif cmd == "LOGOUT":
                conn.sendall(("* BYE logging out\r\n" + tag + " OK LOGOUT done\r\n").encode())
                break
            else:
                conn.sendall((tag + " BAD unrecognized command\r\n").encode())
    except ssl.SSLError as e:
        log("TLS 握手失败（预期于 verify 负控）:", e)
    except OSError as e:
        log("连接异常:", e)
    finally:
        try:
            if f is not None:
                f.close()
        except Exception:
            pass
        try:
            conn.close()
        except Exception:
            pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=0)
    ap.add_argument("--mode", default="plain")
    ap.add_argument("--cert", default="")
    ap.add_argument("--key", default="")
    ap.add_argument("--out", default="")
    a = ap.parse_args()
    REC["mode"] = a.mode
    ctx = make_ctx(a.cert, a.key) if a.mode in ("implicit", "starttls") else None

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", a.port))
    srv.listen(4)
    # 客户端可能在**建连之前**就返回（如非法 tls 值）：不能无限等 accept，否则 harness 的
    #   wait 会挂死（首版实测：S7 卡住整轮）。20s 足够覆盖编译好的客户端建连。
    srv.settimeout(20)
    port = srv.getsockname()[1]
    print("READY %d" % port, flush=True)
    try:
        conn, _ = srv.accept()
    except (socket.timeout, OSError):
        conn = None
    if conn is not None:
        serve_one(conn, a.mode, ctx)
    srv.close()
    if a.out:
        with open(a.out, "w", encoding="utf-8") as fh:
            json.dump(REC, fh, ensure_ascii=False)
    return 0


if __name__ == "__main__":
    sys.exit(main())
