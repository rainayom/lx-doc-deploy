# 二、Linux 服务器安装（jar + systemd + nginx）

目标形态：后端 jar 由 systemd 托管，MySQL 用宿主原生服务，nginx 提供 8089 入口。适用于 openEuler / CentOS / Rocky / Ubuntu。

## 2.1 环境要求

| 项 | 版本 | 备注 |
|---|---|---|
| JDK | **1.8**（必须 8，不要 11/17） | 已验证 BiSheng 1.8.0 / OpenJDK 8 |
| Maven | 3.6+ | 仅构建时需要 |
| MySQL | 8.0 | 库 `lx_doc`，字符集 `utf8mb4` |
| nginx | 1.20+ | 发行版源 1.24 或源码编译 1.30 均可 |
| 内存 | ≥ 2C4G | jar 默认 `-Xms512m -Xmx1024m` |

```bash
# openEuler / CentOS 系
dnf install -y java-1.8.0-openjdk java-1.8.0-openjdk-devel maven nginx mysql-server

java -version      # 期望 1.8.x
mvn -v
```

## 2.2 构建

```bash
git clone https://github.com/wanglin2/lx-doc.git
cd lx-doc
mvn -DskipTests -U clean package
ls -lh lx-core/target/lx-doc.jar
```

首次构建会拉大量依赖，国内建议先配阿里云镜像（`~/.m2/settings.xml` 的 `<mirrors>`）。

前端构建（可选，仓库已带 `lx-doc-web-dist` 时可直接用）：

```bash
cd lx-doc-web
npm install && npm run build      # 产物在 dist/
```

## 2.3 部署目录

```bash
mkdir -p /home/ap/yun/lx-doc-app/{config,logs,data/attachment,data/doc}
cp lx-core/target/lx-doc.jar /home/ap/yun/lx-doc-app/
cp -r lx-doc-web/dist/* /home/ap/yun/lx-doc-web-dist/    # 或解压已有 dist
chmod -R a+rX /home/ap/yun/lx-doc-web-dist
```

> 目录别放在 700 权限的家目录下又不给 nginx 放行，否则会得到 `403` 或 `500 rewrite cycle`，详见 [06-故障排查](06-故障排查.md)。

## 2.4 数据库初始化

```bash
systemctl enable --now mysqld

mysql -uroot -p <<'SQL'
CREATE DATABASE IF NOT EXISTS lx_doc DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
CREATE USER IF NOT EXISTS 'lxdoc'@'%' IDENTIFIED WITH mysql_native_password BY 'ChangeMe_2026';
GRANT ALL PRIVILEGES ON lx_doc.* TO 'lxdoc'@'%';
FLUSH PRIVILEGES;
SQL

mysql -uroot -p lx_doc < doc.sql          # 建表脚本，在源码仓库根目录
mysql -uroot -p -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='lx_doc';"
```

要点：

- 账号认证插件显式用 `mysql_native_password`，避免驱动报 `Public Key Retrieval is not allowed`。
- `doc.sql` 是**完整建表**脚本；仓库 `docs/` 下那些 `V_x_x_x/*.sql` 是版本增量补丁，不能当初始化脚本用。
- 建表后确认 `users`、`app_*`、`doc_*` 等表存在，否则启动会报 `Table 'lx_doc.xxx' doesn't exist`。

## 2.5 后端配置

```bash
vim /home/ap/yun/lx-doc-app/config/application-prod.yml
```

```yaml
spring:
  datasource:
    druid:
      url: jdbc:mysql://127.0.0.1:3306/lx_doc?useUnicode=true&characterEncoding=utf8&autoReconnect=true&allowMultiQueries=true&useSSL=false&allowPublicKeyRetrieval=true&zeroDateTimeBehavior=convertToNull&serverTimezone=Asia/Shanghai
      username: lxdoc
      password: ChangeMe_2026
lx:
  doc:
    fileUpload:
      type: local
      path: /home/ap/yun/lx-doc-app/data/attachment
    docStorage:
      type: local
      path: /home/ap/yun/lx-doc-app/data/doc
log:
  home: /home/ap/yun/lx-doc-app/logs
loglevel: INFO
```

`application-prod.yml` 权限建议 `640`，属主 root，含明文口令不要进版本库。

## 2.6 systemd 托管

`/etc/systemd/system/lx-doc.service`（完整文件见 `deploy/systemd/lx-doc.service`）：

```ini
[Unit]
Description=lx-doc personal cloud document
After=network.target mysqld.service
Wants=mysqld.service
StartLimitIntervalSec=0

[Service]
Type=simple
WorkingDirectory=/home/ap/yun/lx-doc-app
ExecStartPre=/bin/sh -c 'for i in $(seq 1 60); do mysqladmin ping -h127.0.0.1 --silent 2>/dev/null && exit 0; sleep 2; done; echo "MySQL 等待超时"; exit 1'
ExecStart=/usr/bin/java -server -Xms512m -Xmx1024m -jar /home/ap/yun/lx-doc-app/lx-doc.jar --spring.profiles.active=prod --spring.config.location=classpath:/,/home/ap/yun/lx-doc-app/config/
Restart=always
RestartSec=10
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

```bash
systemctl daemon-reload
systemctl enable --now lx-doc
systemctl status lx-doc --no-pager
ss -lntp | grep 9222
curl -I http://127.0.0.1:9222/    # 404 属正常：根路径无映射
```

`ExecStartPre` 那段等待很重要：MySQL 起得比应用慢时，没有它应用会连不上库直接退出，然后被 `Restart=always` 反复拉起刷日志。

## 2.7 nginx 入口

`/etc/nginx/conf.d/lx-doc.conf`（完整文件见 `deploy/nginx/lx-doc.conf`）：

```nginx
server {
    listen       8089;
    server_name  _;

    root  /home/ap/yun/lx-doc-web-dist;
    index index.html;
    client_max_body_size 500m;

    location / { try_files $uri $uri/ /index.html; }

    # 子应用：/doc/123、/markdown/2 回退到子目录自己的 index.html
    location ~ ^/(.+)/(\d+)(/)*$ {
        set $path_part $1;
        root /home/ap/yun/lx-doc-web-dist;
        index index.html;
        try_files $path_part $path_part/ /$path_part/index.html;
    }

    location /static/ { alias /home/ap/yun/lx-doc-app/data/attachment/; try_files $uri $uri/ /index.html; }

    location /api {
        proxy_pass http://127.0.0.1:9222;
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_read_timeout 120s;
    }
}
```

```bash
nginx -t && systemctl enable --now nginx && systemctl reload nginx
```

**权限三连**（源码编译 nginx 时最容易忘）：

```bash
chmod -R a+rX /home/ap/yun/lx-doc-web-dist
chmod -R a+rX /home/ap/yun/lx-doc-app/data/attachment
setfacl -m u:nginx:rx /home/ap/yun     # 家目录 other::--- 时，worker 连目录都穿不过去
```

## 2.8 分机部署（前端与后端不同机）

常见形态：一台跑 nginx 当前端入口，一台跑 jar + MySQL。

| 主机 | 角色 |
|---|---|
| `192.168.7.130` | nginx 8089、前端 dist |
| `192.168.7.131` | lx-doc.jar 9222、MySQL |

改动只有一处：nginx 里的 `proxy_pass` 指向后端机器，同时后端 9222 需对前端机放行。

```nginx
location ^~ /api/    { proxy_pass http://192.168.7.131:9222; ... }
location ^~ /static/ { proxy_pass http://192.168.7.131:9222; ... }
```

```bash
# 后端机
firewall-cmd --permanent --add-rich-rule='rule family=ipv4 source address=192.168.7.130 port port=9222 protocol=tcp accept'
firewall-cmd --reload
```

后端不要直接把 9222 暴露到不可信网络。

## 2.9 源码编译 nginx 的自启

发行版 nginx 自带 unit，编译版没有，必须自己补一个，否则**重启后 8089 就没了**（这是线上最常见的一次「打不开」）：

```ini
# /etc/systemd/system/lx-doc-nginx.service
[Unit]
Description=lx-doc nginx frontend (8089)
After=network-online.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=/home/ap/yun/nginx/logs/nginx.pid
ExecStart=/home/ap/yun/nginx/sbin/nginx -c /home/ap/yun/nginx/conf/nginx.conf
ExecReload=/home/ap/yun/nginx/sbin/nginx -c /home/ap/yun/nginx/conf/nginx.conf -s reload
ExecStop=/home/ap/yun/nginx/sbin/nginx -c /home/ap/yun/nginx/conf/nginx.conf -s quit
Restart=on-failure
RestartSec=5
LimitNOFILE=65535
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
```

```bash
systemctl daemon-reload && systemctl enable --now lx-doc-nginx
systemctl is-enabled lx-doc-nginx     # enabled
```

`Type=forking` + `PIDFile` 是关键：nginx master 会 fork 到后台，用 `simple` 会误判服务已退出。