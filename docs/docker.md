# Docker で常時動かす

サーバーと PWA を 1 つのコンテナで動かします。止まっても自動で再起動し（`restart: unless-stopped`）、
ログは Docker が 10 MB × 3 世代で回し、健康状態は `docker compose ps` で見られます。
Raspberry Pi 4（64 ビット、Docker Compose v5）で確かめました。

## 準備

```
cp server/.env.example server/.env && chmod 600 server/.env   # BDZBRIDGE_API_TOKEN を設定
mkdir -p data                                                 # 先に自分で作る（Docker に作らせると root の持ち物になる）
```

`server/.env` と `data/` はイメージに入りません（`.dockerignore`）。コンテナは UID 1000 で動くので、
`data/` の持ち主が違うときは `BDZBRIDGE_UID` と `BDZBRIDGE_GID` を合わせます。

## 起動・更新・停止

```
docker compose up -d --build       # 起動（初回はビルドに数分）
docker compose ps                  # STATUS が healthy になれば動いている
docker compose logs -f --tail 100
git pull && docker compose up -d --build   # 更新
docker compose down                # 停止（data/ は残る）
```

- ネットワークはホストのものをそのまま使います（`network_mode: host`）。レコーダーの探索（SSDP）と
  Wake-on-LAN がブロードキャストを使うためです。待ち受けるアドレスとポートは `server/.env` の
  `BDZBRIDGE_BIND_HOST` と `BDZBRIDGE_BIND_PORT` のとおりです。
- コンテナは読み取り専用のルートファイルシステム、全 capability を外し、`no-new-privileges` で動きます。
- 健康チェックは 30 秒ごとに `/api/v1/health` を見ます。トークンは要らず、`{"status":"ok"}` のほかは何も
  返しません。番組表の更新の処理が止まっていると 503 になり、`unhealthy` と出ます。このリクエストはログに出しません。
  `BDZBRIDGE_BIND_HOST` を `127.0.0.1` 以外の 1 つのアドレスにしたときは、健康チェックが届かないので
  `0.0.0.0` にするか、`compose.yaml` の健康チェックを外してください。

## 外出先から使う（Tailscale の例）

レコーダーの API は無認証なので、サーバーのポートをインターネットに直接出さないでください。Tailscale なら、
`BDZBRIDGE_BIND_HOST=127.0.0.1` のまま、サーバーを動かしているマシンで

```
tailscale serve --bg --https=8443 http://127.0.0.1:8000
```

とすると、自分の tailnet の端末からだけ `https://<マシン名>.<tailnet>.ts.net:8443/` で開けます。証明書は
Tailscale が用意するので、Android の Chrome でも PWA としてインストールできます（HTTPS が要るため）。
**Funnel（インターネットへの公開）は使わないでください。** `tailscale serve status` で、そのポートに
「Funnel on」が付いていないことを確かめます。やめるときは `tailscale serve --https=8443 off` です。
