window.safeFetch = async (url, options, actionName, type = 'json') => {
    const res = await fetch(url, options).catch(() => null);
    if (!res || !res.ok) {showinbox(res?.status ? `${actionName}失败 (状态码: ${res.status})` : '设备连接已断开。');return null;}
    try {return type === 'json' ? await res.json() : await res.text();} catch (e) {
        showinbox(`${actionName}数据解析异常，请检查接口返回格式。`);return null;}
};
// AD = Hash(Hash(rd0 + rd1) + RD), 逻辑参考自service.js，生成goform接口校验参数AD
window.getAD = async () => {
    const data = await safeFetch('/goform/goform_get_cmd_process?cmd=RD', {}, '获取校验凭证');
    if (!data?.RD) {showinbox("凭证解析异常：RD缺失，请登录");return null;}
    const dB = paswordAlgorithmsCookie(rd0 + rd1);
    return paswordAlgorithmsCookie(dB + data.RD);
};
// 这是中兴官方锁频接口，后台需处于登录状态。在左下方输入框输入频段，然后在f12控制台输入ztebandlock();就能调用。输入频段值建议为十六进制字符串(带有0x前缀)。计算方法：频段值N，2^(N-1)，再转成十六进制，如B3则2^2=4, 十六进制为0x4。多个频段值将它们的十六进制值相加就行了，全选为0x1E200000095
window.ztebandlock = async () => {
    const band = cmdContainer.value.trim();
    if (!band) return showinbox("请输入频段数值！");
    const ADtoken = await getAD();
    if (!ADtoken) return;
    const res = await safeFetch('/goform/goform_set_cmd_process', {
        method: 'POST',
        body: new URLSearchParams({
            isTest: 'false', 
            goformId: 'SET_NETWORK_BAND_LOCK', 
            lte_band_lock: band, 
            AD: ADtoken 
        })}, '中兴官方锁频');
    if (res) {showinbox("锁定成功, 稍等生效。");await resetmodem();}
};
const cmdContainer = document.getElementById('cmdInput')
window.evalcmd = async (cmd, show = false) => {
    const finalCmd = cmd || cmdContainer.value.trim();
    if (!finalCmd) return showinbox("请输入命令!");
    if (!cmd) {showinbox(`正在执行：${finalCmd} ...`);}
    const text = await safeFetch('/cgi-bin/upload/shell', {
        method: 'POST',
        body: finalCmd,
        headers: {'Content-Type': 'text/plain'}
    }, '执行Shell命令', 'text');
    if (text && (show || !cmd)) {showinbox(text)};return text;
};
const resultBox = document.getElementById('resultBox');
window.showinbox = (res) => {resultBox.textContent = res;};
let checkboxes = null;
const container = document.getElementById('band-container');
const button = document.getElementById('band-btn');
window.refreshband = async () => {
    const res = await evalcmd('at "AT+ZLTEBAND?" 1');
    if (!res) return;
    const match = res.match(/^_(\d+),(\d+),(\d+),(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)_$/m);
    if (!match) return alert(`频段解析失败：${res}`);
    const bytes = new Uint8Array(9);
    for (let i = 0; i < 9; i++) {bytes[i] = match[i + 1] | 0;}
    for (const cb of checkboxes) {
        const bit = cb._bitPos;
        cb.checked = (bytes[bit >> 3] >> (bit & 7)) & 1;
    }
};
window.showband = async () => {
    if (container.dataset.loaded) {
        const isHidden = container.style.display === 'none';
        container.style.display = isHidden ? 'block' : 'none';
        button.textContent = isHidden ? '收起面板' : '频段选择';
        if (isHidden) refreshband();return; 
    }
    const html = await safeFetch('./tmpl/bandlock.html', {}, '获取频段面板', 'text');
    if (!html) {container.innerHTML = '<span style="color:red;">请检查./tmpl/bandlock.html或网络状态。</span>';return;}
    container.innerHTML = html;
    checkboxes = container.querySelectorAll('input');
    checkboxes.forEach(cb => {cb._bitPos = (cb.value - 1) | 0;});
    container.dataset.loaded = "1";
    container.style.display = 'block';
    button.textContent = '收起面板';
    refreshband();
};
window.lockSelectedBands = async () => {
    if (!confirm("确定锁定勾选的频段吗？")) return;
    const bytes = new Uint8Array(9);
    for (const cb of checkboxes) {
        if (!cb.checked) continue;
        const bit = cb._bitPos;
        bytes[bit >> 3] |= (1 << (bit & 7));
    }
    const res = await evalcmd(`at AT+ZLTEBAND=${bytes.join(',')} 1`);
    if (!res || res.includes("_ERROR_")) {return alert(`锁定失败：${res}`);}
    showinbox("锁定成功, 正在重启网络...");
    await resetmodem(); 
    refreshband();
};
const sleep = ms => new Promise(r => setTimeout(r, ms));
window.resetmodem = async () => {
    await evalcmd('at "AT+CFUN=0"');
    await sleep(500);
    await evalcmd('at "AT+CFUN=1"');
    showinbox("网络已重启。");
};
window.ADB = async (option) => {
    if (option !== '1' && option !== '0') return;
    const act = (option === '1') ? "开启" : "关闭";
    if (!confirm(`确定${act}ADB？`)) return;
    const res = await safeFetch('/goform/goform_set_cmd_process', {
        method: 'POST',
        body: new URLSearchParams({ goformId: 'SET_DEVICE_MODE', debug_enable: option })
    }, '开关ADB');
    if (res) showinbox(`操作成功！已发送${act}ADB指令，设备即将重启。`);
};
window.setDefaultBand = async () => {
    if (!confirm('重置频段（全选所有频段）吗？')) return;
    const res = await evalcmd('at "AT+ZLTEBAND=" 1');
    if (!res || res.includes("_ERROR_")) return alert(`恢复默认频段失败：${res}`);
    showinbox("重置成功, 正在重启网络...");
    await resetmodem();
    refreshband();
};
// DNS黑白名单，后端是/opt/myconf/dnsfilter.sh，面板是./tmpl/dnsfilter.html
const DNSSH = '/opt/myconf/dnsfilter.sh';
const dnsContainer = document.getElementById('dns-container');
const dnsButton = document.getElementById('dns-btn');
const dnsEl = id => document.getElementById(id);
// 把hosts、adblock、网址等格式整理成纯域名，返回{list: 去重后的域名数组, bad: 无法识别的行}
window.parseDomains = (text) => {
    const set = new Set(), bad = [];
    for (const raw of text.split('\n')) {
        let s = raw.trim().toLowerCase();
        if (s[0] === '!') continue;
        s = s.replace(/#.*$/, '').trim();
        if (!s) continue;
        const t = s.split(/\s+/);
        if (t.length === 2 && /^[\da-f.:]+$/.test(t[0])) s = t[1];
        else if (t.length > 1) {bad.push(raw.trim());continue;}
        s = s.replace(/^\|\|/, '').replace(/\^.*$/, '').replace(/^[a-z]+:\/\//, '').replace(/[\/?].*$/, '').replace(/:\d+$/, '').replace(/^(\*\.)+/, '').replace(/^\.+|\.+$/g, '');
        try {if (/[^\x00-\x7f]/.test(s)) s = new URL('http://' + s).hostname;} catch (e) {}
        if (/^[a-z0-9_]([a-z0-9_.-]*[a-z0-9_])?$/.test(s) && !/^[\d.]+$/.test(s)) set.add(s); else bad.push(raw.trim());
    }
    return {list: [...set].sort(), bad};
};
const renderdns = (res) => {
    const start = res ? res.lastIndexOf('@@DNSFILTER@@') : -1;
    if (start < 0) {dnsEl('dns-status').textContent = `读取失败，请确认已推送${DNSSH}并chmod 755`;return false;}
    const body = res.slice(start);
    const part = (from, to) => body.slice(body.indexOf(from) + from.length, body.indexOf(to)).trim();
    const st = {};
    for (const line of part('@@DNSFILTER@@', '@@BLACK@@').split('\n')) {
        const i = line.indexOf('=');
        if (i > 0) st[line.slice(0, i)] = line.slice(i + 1);
    }
    dnsEl('dns-enabled').checked = st.enabled === '1';
    dnsEl('dns-upstream').value = st.upstream || '';
    for (const r of document.getElementsByName('dns-mode')) r.checked = r.value === (st.mode || 'black');
    dnsEl('dns-black').value = part('@@BLACK@@', '@@WHITE@@');
    dnsEl('dns-white').value = part('@@WHITE@@', '@@END@@');
    dnsEl('dns-black-tip').textContent = `${st.black || 0}条` + (st.mode === 'white' ? '（白名单域名下要拦截的子域名）' : '（拦截）');
    dnsEl('dns-white-tip').textContent = `${st.white || 0}条` + (st.mode === 'white' ? '（只放行这些）' : '（黑名单域名下要放行的子域名）');
    const status = dnsEl('dns-status');
    if (st.enabled !== '1') {status.textContent = '未启用';status.style.color = '';}
    else if (st.running === '1' && st.rules === '1') {status.textContent = `运行中（${st.mode === 'white' ? '白名单模式' : '黑名单模式'}）`;status.style.color = 'green';}
    else {status.textContent = `异常：${st.running === '1' ? '' : 'dnsmasq未运行 '}${st.rules === '1' ? '' : 'iptables规则未生效'}`;status.style.color = 'red';}
    return true;
};
window.refreshdns = async () => renderdns(await evalcmd(`${DNSSH} dump`));
window.showdns = async () => {
    if (dnsContainer.dataset.loaded) {
        const isHidden = dnsContainer.style.display === 'none';
        dnsContainer.style.display = isHidden ? 'block' : 'none';
        dnsButton.textContent = isHidden ? '收起DNS' : 'DNS过滤';
        if (isHidden) refreshdns();return;
    }
    const html = await safeFetch('./tmpl/dnsfilter.html', {}, '获取DNS过滤面板', 'text');
    dnsContainer.style.display = 'block';
    if (!html) {dnsContainer.innerHTML = '<span style="color:red;">请检查./tmpl/dnsfilter.html或网络状态。</span>';return;}
    dnsContainer.innerHTML = html;
    dnsContainer.dataset.loaded = "1";
    dnsButton.textContent = '收起DNS';
    refreshdns();
};
window.savedns = async () => {
    const black = parseDomains(dnsEl('dns-black').value), white = parseDomains(dnsEl('dns-white').value);
    const bad = black.bad.concat(white.bad);
    if (bad.length && !confirm(`以下${bad.length}行不是合法域名，将被忽略：\n${bad.slice(0, 10).join('\n')}`)) return;
    const upstream = dnsEl('dns-upstream').value.trim().split(/[\s,;]+/).filter(Boolean);
    if (upstream.some(s => !/^(\d{1,3}\.){3}\d{1,3}$/.test(s) && !/^[0-9a-f:]*:[0-9a-f:]*$/i.test(s))) return alert('上游DNS请填IP地址，多个用空格分隔');
    const enabled = dnsEl('dns-enabled').checked ? 1 : 0;
    const mode = document.querySelector('input[name="dns-mode"]:checked')?.value === 'white' ? 'white' : 'black';
    if (enabled && mode === 'white' && !white.list.length) return alert('白名单模式下白名单不能为空，否则所有域名都无法解析');
    if (enabled && !upstream.length) return alert('请填写上游DNS');
    showinbox('正在保存DNS过滤设置...');
    const res = await evalcmd(`${DNSSH} save ${enabled} ${mode} "${upstream.join(' ')}" <<'DNSEOF'\n${black.list.join('\n')}\n@@WHITE@@\n${white.list.join('\n')}\nDNSEOF\n${DNSSH} dump`);
    if (renderdns(res)) showinbox(`DNS过滤设置已保存，黑名单${black.list.length}条，白名单${white.list.length}条。客户端已有的DNS缓存过期后生效。`);
    else showinbox(`保存失败：${res || ''}`);
};
