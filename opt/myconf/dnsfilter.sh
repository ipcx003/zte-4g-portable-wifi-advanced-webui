#!/bin/sh
# DNS黑白名单：基于设备自带的dnsmasq，另起一个只负责过滤的实例监听$PORT端口，
# 再用iptables把局域网发往任意服务器53端口的DNS请求DNAT到这个实例，原厂dnsmasq不受影响。
# 用法：dnsfilter.sh start|stop|restart|enable|disable|status|dump
#       dnsfilter.sh add|del black|white 域名
#       dnsfilter.sh save 0|1 black|white "上游DNS" （名单从标准输入读，黑名单在前，@@WHITE@@一行之后是白名单）
DIR=${DNSFILTER_DIR:-/etc_rw/dnsfilter}
RUN=${DNSFILTER_RUN:-/tmp/dnsfilter}
PORT=5335
LAN_IF=${DNSFILTER_IF:-br0}
BLOCK_IP=0.0.0.0
CHAIN=DNSFILTER
MARK=@@WHITE@@

ENABLED=0
MODE=black
UPSTREAM="223.5.5.5 223.6.6.6"
mkdir -p "$DIR" "$RUN"
[ -f "$DIR/config" ] && . "$DIR/config"
[ -f "$DIR/black.list" ] || : > "$DIR/black.list"
[ -f "$DIR/white.list" ] || : > "$DIR/white.list"

# 每行一个域名，只保留合法字符，注释和空行丢弃
clean() {
    tr -d ' \t\r' | tr 'A-Z' 'a-z' | sed -n 's/^[a-z0-9_][a-z0-9_.-]*$/&/p' | sort -u
}
save_config() {
    printf 'ENABLED=%s\nMODE=%s\nUPSTREAM="%s"\n' "$ENABLED" "$MODE" "$UPSTREAM" > "$DIR/config"
}
lanip() {
    ip=$(nv get lan_ipaddr 2>/dev/null)
    [ -n "$ip" ] || ip=$(ifconfig $LAN_IF 2>/dev/null | sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p')
    echo "$ip"
}
# zte_mifi切换网络时会killall -9 dnsmasq，所以复制一份改名运行，免得被误杀
daemon_bin() {
    BIN=$DIR/dnsfilterd
    if [ ! -x "$BIN" ]; then
        for d in /usr/sbin /sbin /bin /usr/bin; do
            [ -x $d/dnsmasq ] && cp $d/dnsmasq "$BIN" 2>/dev/null && chmod 755 "$BIN" && break
        done
    fi
    "$BIN" -v >/dev/null 2>&1 || BIN=dnsmasq
}
# 域名匹配规则是“越具体越优先”：
# 黑名单模式：address=/黑/ 拦截，server=/白/# 放行黑名单域名下的例外子域名
# 白名单模式：address=/#/ 拦截全部，server=/白/# 放行，address=/黑/ 拦截白名单域名下的例外子域名
gen_conf() {
    {
        echo "port=$PORT"
        echo "interface=$LAN_IF"
        echo "bind-interfaces"
        echo "no-resolv"
        echo "no-hosts"
        echo "cache-size=300"
        echo "pid-file=$RUN/pid"
        for s in $UPSTREAM; do echo "server=$s"; done
        [ "$MODE" = white ] && echo "address=/#/$BLOCK_IP"
        clean < "$DIR/black.list" | sed "s|.*|address=/&/$BLOCK_IP|"
        clean < "$DIR/white.list" | sed 's|.*|server=/&/#|'
    } > "$RUN/dnsmasq.conf"
}
alive() {
    [ -f "$RUN/pid" ] && kill -0 "$(cat "$RUN/pid")" 2>/dev/null
}
stop_daemon() {
    alive && kill "$(cat "$RUN/pid")" 2>/dev/null
    rm -f "$RUN/pid"
}
start_daemon() {
    stop_daemon
    gen_conf
    daemon_bin
    "$BIN" -C "$RUN/dnsmasq.conf"
}
# 优先REJECT让客户端立刻回落，内核没有REJECT就DROP
rej() {
    "$@" -p tcp --dport 853 -j REJECT --reject-with tcp-reset 2>/dev/null || "$@" -p tcp --dport 853 -j DROP 2>/dev/null
}
rules_off() {
    for t in iptables ip6tables; do
        while $t -D INPUT -i $LAN_IF -j $CHAIN 2>/dev/null; do :; done
        while $t -D FORWARD -i $LAN_IF -j $CHAIN 2>/dev/null; do :; done
        $t -F $CHAIN 2>/dev/null
        $t -X $CHAIN 2>/dev/null
    done
    while iptables -t nat -D PREROUTING -i $LAN_IF -j $CHAIN 2>/dev/null; do :; done
    iptables -t nat -F $CHAIN 2>/dev/null
    iptables -t nat -X $CHAIN 2>/dev/null
}
rules_on() {
    rules_off
    ip=$(lanip)
    [ -n "$ip" ] || { echo "取不到$LAN_IF的IP"; return 1; }
    # IPv4：所有DNS请求（不管客户端填的哪个DNS服务器）都转给过滤实例
    iptables -t nat -N $CHAIN
    iptables -t nat -A $CHAIN -p udp --dport 53 -j DNAT --to-destination $ip:$PORT
    iptables -t nat -A $CHAIN -p tcp --dport 53 -j DNAT --to-destination $ip:$PORT
    iptables -t nat -I PREROUTING -i $LAN_IF -j $CHAIN
    # 放行过滤实例端口，拦DoT(853)防绕过
    iptables -N $CHAIN
    iptables -A $CHAIN -p udp --dport $PORT -j ACCEPT
    iptables -A $CHAIN -p tcp --dport $PORT -j ACCEPT
    rej iptables -A $CHAIN
    iptables -I INPUT -i $LAN_IF -j $CHAIN
    iptables -I FORWARD -i $LAN_IF -j $CHAIN
    # IPv6没有NAT，直接拦掉v6的DNS和DoT，客户端会回落到IPv4的DNS
    ip6tables -N $CHAIN 2>/dev/null || return 0
    ip6tables -A $CHAIN -p udp --dport 53 -j REJECT 2>/dev/null || ip6tables -A $CHAIN -p udp --dport 53 -j DROP
    ip6tables -A $CHAIN -p tcp --dport 53 -j REJECT 2>/dev/null || ip6tables -A $CHAIN -p tcp --dport 53 -j DROP
    rej ip6tables -A $CHAIN
    ip6tables -I INPUT -i $LAN_IF -j $CHAIN
    ip6tables -I FORWARD -i $LAN_IF -j $CHAIN
}
rules_ok() {
    iptables -t nat -L PREROUTING -n 2>/dev/null | grep -q $CHAIN &&
    iptables -t nat -L $CHAIN -n 2>/dev/null | grep -q "$(lanip):$PORT" &&
    iptables -L FORWARD -n 2>/dev/null | grep -q $CHAIN
}
# 原厂程序重拨、改防火墙时可能清空iptables，定时自愈
watchdog() {
    while sleep 30; do
        alive || start_daemon
        rules_ok || rules_on
    done
}
stop_watchdog() {
    [ -f "$RUN/watch.pid" ] && kill "$(cat "$RUN/watch.pid")" 2>/dev/null
    rm -f "$RUN/watch.pid"
}
do_stop() {
    stop_watchdog
    rules_off
    stop_daemon
}
do_start() {
    stop_watchdog
    # 实例起不来就不加转发规则，否则全网DNS都会断
    if start_daemon && sleep 1 && alive; then
        rules_on
    else
        rules_off
        echo "dnsmasq启动失败，未启用过滤"
    fi
    watchdog >/dev/null 2>&1 </dev/null &
    echo $! > "$RUN/watch.pid"
}
apply() {
    if [ "$ENABLED" = 1 ]; then do_start; else do_stop; fi
}
status() {
    echo "enabled=$ENABLED"
    echo "mode=$MODE"
    echo "upstream=$UPSTREAM"
    alive && echo "running=1" || echo "running=0"
    rules_ok && echo "rules=1" || echo "rules=0"
    echo "black=$(clean < "$DIR/black.list" | wc -l | tr -d ' ')"
    echo "white=$(clean < "$DIR/white.list" | wc -l | tr -d ' ')"
}
list_file() {
    case "$1" in
        black|white) echo "$DIR/$1.list" ;;
        *) echo "名单只能是black或white" >&2; exit 1 ;;
    esac
}

case "$1" in
    start|restart|reload) apply ;;
    stop) do_stop ;;
    enable) ENABLED=1; save_config; apply ;;
    disable) ENABLED=0; save_config; apply ;;
    save)
        [ "$2" = 1 ] && ENABLED=1 || ENABLED=0
        [ "$3" = white ] && MODE=white || MODE=black
        up=$(echo "$4" | tr -c '0-9a-fA-F.:\n' ' ')
        [ -n "$(echo $up)" ] && UPSTREAM=$(echo $up)
        cat > "$RUN/in"
        sed -n "/^$MARK\$/q;p" "$RUN/in" | clean > "$DIR/black.list"
        sed "1,/^$MARK\$/d" "$RUN/in" | clean > "$DIR/white.list"
        rm -f "$RUN/in"
        save_config
        apply
        ;;
    add)
        f=$(list_file "$2") || exit 1
        { cat "$f"; echo "$3"; } | clean > "$RUN/in" && mv "$RUN/in" "$f"
        apply
        ;;
    del)
        f=$(list_file "$2") || exit 1
        d=$(echo "$3" | clean)
        grep -vx "$d" "$f" > "$RUN/in"; mv "$RUN/in" "$f"
        apply
        ;;
    status) status ;;
    dump)
        echo "@@DNSFILTER@@"
        status
        echo "@@BLACK@@"
        clean < "$DIR/black.list"
        echo "@@WHITE@@"
        clean < "$DIR/white.list"
        echo "@@END@@"
        ;;
    *) sed -n '2,6p' "$0" ;;
esac
