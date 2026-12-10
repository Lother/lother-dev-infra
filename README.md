# lother-dev-infra

個人網域 [lother.dev](https://lother.dev/) 的伺服器設定：單台 Linode 主機，Nginx 跑在 Docker 裡，前面由 fail2ban 擋掃描，憑證走 Let's Encrypt DNS-01。這裡是實際上線的設定，拿掉了憑證、金鑰與主機位址。

評分可以直接查：[SSL Labs](https://www.ssllabs.com/ssltest/analyze.html?d=lother.dev)・[Security Headers](https://securityheaders.com/?q=lother.dev&followRedirects=on)

## 架構

```
Internet ──▶ iptables（DOCKER-USER：fail2ban 封鎖）──▶ nginx 容器（80 / 443 TCP / 443 UDP）
                     ▲                                        │ access log → stdout
                     │                                        ▼
              fail2ban（systemd backend）◀──────────── journald
                     │
                     └─ watchdog（每 15 分鐘）／每日報告 ──▶ msmtp 寄信

dehydrated ──▶ lexicon ──▶ Cloudflare DNS（_acme-challenge TXT）──▶ 新憑證 ──▶ nginx reload
```

## 目錄

| 路徑 | 內容 |
|---|---|
| `nginx/Dockerfile` | 從原始碼編譯 Nginx：自帶 OpenSSL、headers-more，只編入用得到的模組 |
| `nginx/nginx.conf` | TLS、安全標頭、log 格式 |
| `nginx/sites.d/default.conf` | catch-all、HTTP→HTTPS、HTTP/2 與 HTTP/3、Longview 監控端點 |
| `fail2ban/filter.d/` | `nginx-scan`（漏洞探測）與 `nginx-4xx`（大量錯誤）兩個 filter |
| `fail2ban/jail.d/` | 對 Docker 容器生效的 jail，以及跨 jail 的累犯封鎖 |
| `fail2ban/watchdog/` | 偵測 fail2ban 停擺並自動重啟、每日封鎖報告、寄信設定範例 |
| `letsencrypt/` | dehydrated 更新腳本與 Cloudflare DNS-01 hook |
| `tests/` | 用 `fail2ban-regex` 驗證 filter 的範例 log |

## 設計重點

### Nginx：自編、最小化
- 從原始碼編譯，**驗證來源**：Nginx tarball 必須帶有官方簽章金鑰之一的有效 GPG 簽章，OpenSSL 比對官方 SHA-256。
- 自帶 OpenSSL，TLS 1.3 可用後量子混合金鑰交換 `X25519MLKEM768`。
- 用 `--without-*` 拿掉 SSI、FastCGI、autoindex、basic auth 等這個靜態站用不到的模組，縮小攻擊面。
- 設定檔與憑證在執行時才掛載，映像檔本身不含任何站台資料。

### TLS 與安全標頭
- 只接受 TLS 1.2／1.3，關閉 session ticket；HTTP/2 與 HTTP/3（QUIC）同時開啟，以 `Alt-Svc` 宣告。
- 嚴格 CSP：`default-src 'self'`，唯一一段 inline script 用 **hash 白名單**放行，不用 `unsafe-inline`。
- HSTS（含子網域）、`X-Frame-Options`、`Referrer-Policy: no-referrer`、CORP、`nosniff`，以及 [security.txt](https://lother.dev/.well-known/security.txt)。
- 安全標頭全部放在 `http` 區塊：Nginx 的 `add_header` 一旦在 `server`／`location` 出現就不再繼承上層，註解裡寫明了這個陷阱。

### 不認識的連線直接關掉
- catch-all server：沒列出的 Host 或 SNI 一律 `444` 關閉連線，TLS 交握直接拒絕（`ssl_reject_handshake`）。
- 直接用 IP 連的請求也回 `444`：正常訪客不會這樣連，只有掃描器會。
- `favicon.ico`、`apple-touch-icon` 回 `204` 而不是 `404`，避免瀏覽器的例行請求被算進 fail2ban 的錯誤次數。

### fail2ban：對 Docker 生效
- Docker 公開的連接埠會繞過 `INPUT` chain，所以封鎖寫在 **`DOCKER-USER`**，並用 `protocol = all` 一起擋掉 UDP 443（HTTP/3）。
- Nginx 的 log 走 stdout 進 journald，fail2ban 用 **systemd backend** 直接讀，不需要掛載 log 檔；filter 同時相容 journald 前綴與一般 log 檔。
- 兩層 filter：
  - `nginx-scan`：這個站只提供 `.html`／`.ics`／`.txt`，任何對 `.php`、`.env`、備份檔、`/wp-`、`phpmyadmin` 的請求一定是掃描器，**2 次就封**，並保留 ACME 與 security.txt 路徑。
  - `nginx-4xx`：10 分鐘內 10 次 400／403／404／405／444。
- `bantime.increment`：重複被封時間加倍，最長 4 週；`recidive` 對一週內被封 3 次的位址，主機與容器一起封 4 週。

### fail2ban 自我監控
- systemd backend 在 journald 重啟後可能**靜默停止讀取**：fail2ban 還在跑，但不再封鎖任何人。
- watchdog 每 15 分鐘比對：sshd 的 journal 有攻擊紀錄，fail2ban 卻一筆都沒偵測到，就判定卡住、自動重啟並寄信通知。
- 另外讓 fail2ban 跟著 journald 一起重啟（`PartOf=systemd-journald.service`），從根本減少卡住的機會。
- 每天寄一封報告：各 jail 的封鎖數、最常被封的位址、目前封鎖中的數量、watchdog 重啟紀錄。

### 憑證：DNS-01
- 用 dehydrated + lexicon 透過 Cloudflare API 寫入 `_acme-challenge` TXT 紀錄，可以申請萬用字元憑證，也不需要開放 80 port 給驗證。
- hook 會直接查該網域的權威 DNS，確認 TXT 已生效才繼續，不靠固定等待時間。
- Cloudflare 權杖只給 `Zone:Read` 與 `DNS:Edit`，限定單一網域；只有憑證真的更新時才 reload Nginx。

## 部署

```sh
# Nginx
docker build -t nginx-custom nginx/
docker run -d --name nginx --restart unless-stopped \
  -p 80:80 -p 443:443 -p 443:443/udp \
  --log-driver journald \
  -v "$PWD/nginx/nginx.conf:/etc/nginx/nginx.conf:ro" \
  -v "$PWD/nginx/sites.d:/etc/nginx/sites.d:ro" \
  -v /opt/letsencrypt.sh/certs:/etc/nginx/conf.d/certs:ro \
  -v /srv/www:/data/default:ro \
  nginx-custom

# fail2ban
cp fail2ban/filter.d/*.conf /etc/fail2ban/filter.d/
cp fail2ban/jail.d/*.local  /etc/fail2ban/jail.d/
install -m755 fail2ban/watchdog/*.sh /usr/local/sbin/
cp fail2ban/watchdog/*.service fail2ban/watchdog/*.timer /etc/systemd/system/
install -D fail2ban/watchdog/journald.conf /etc/systemd/system/fail2ban.service.d/journald.conf
install -D fail2ban/watchdog/fail2ban-alerts.conf /etc/conf.d/fail2ban-alerts
systemctl daemon-reload
systemctl enable --now fail2ban-watchdog.timer fail2ban-report.timer
systemctl restart fail2ban
```

`sites.d/default.conf` 裡的 `x.x.x.x` 換成主機的公開 IP；`msmtprc.example`、`lexicon.env.example` 複製成正式檔名後填入帳密並 `chmod 600`（`.gitignore` 已排除）。

## 測試

```sh
shellcheck fail2ban/watchdog/*.sh letsencrypt/update.sh letsencrypt/hooks/lexicon/hook.sh
tests/run.sh   # 需要 fail2ban-regex
```

`tests/` 裡的範例 log：`203.0.113.x`（掃描器）每一行都必須被 filter 抓到，`198.51.100.x`（正常訪客、ACME 驗證、security.txt、favicon）一行都不能被抓到。CI 每次 push 都會跑。

## 授權

MIT
