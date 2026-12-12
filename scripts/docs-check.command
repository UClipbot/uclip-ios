#!/bin/zsh -f
set -eu
exec /usr/bin/python3 - <<'PY'
import http.client, os, pathlib, ssl, sys
host = 'router.whiteskirt.top'
source = pathlib.Path.home()/'.config/project-docs/api-read-token'
conn = http.client.HTTPSConnection(host, 15173, timeout=15, context=ssl.create_default_context())
try:
    conn.connect()
    print('文档服务 TLS 连接成功。')
    token = (source.read_text() if source.is_file() else os.getenv('PROJECT_DOCS_TOKEN', '')).strip()
    if not token:
        sys.exit('请配置 api-read-token 或注入只读 PROJECT_DOCS_TOKEN。')
    if not token.isascii() or any(c.isspace() or not c.isprintable() for c in token):
        sys.exit('请检查只读令牌格式。')
    conn.request('GET','/api/workspace/project-docs/source/uclip/',headers={'Authorization':'Bearer '+token})
    response = conn.getresponse()
    if response.status != 200:
        sys.exit('文档清单请求失败，HTTP %d' % response.status)
    print('UClip 清单读取成功，共 %d 字节。' % len(response.read()))
except (OSError, http.client.HTTPException, ValueError) as exc:
    sys.exit('连接或读取失败（%s），请检查 DNS、网络、证书及只读凭据。' % type(exc).__name__)
finally:
    conn.close()
PY
