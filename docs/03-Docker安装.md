# 三、Docker 安装

三种用法，按需选择：

| 方式 | 命令量 | 适用 |
|---|---|---|
| A. 官方镜像 | 一条 `docker run` | 只想跑起来看看 |
| B. 源码构建单容器 | `docker build` + `docker run` | 前端后端塞一个容器，像虚拟机一样用 |
| C. docker compose（推荐） | `docker compose up -d --build` | mysql + 应用 + nginx 三容器，工程化 |

## 3.1 前提

```bash
# openEuler 24.03
dnf install -y docker
systemctl enable --now docker
docker info | grep -E 'Server Version|Storage Driver'
```

镜像加速（可选，国内拉 `mysql:8.0`、`openjdk:8` 会比较慢）：

```json
{
  "registry-mirrors": ["https://docker.1ms.run", "https://docker.xuanyuan.me"],
  "log-driver": "json-file",
  "log-opts": { "max-size": "100m", "max-file": "3" }
}
```

存为 `/etc/docker/daemon.json` 后 `systemctl restart docker`。

## 3.2 方式 A：官方镜像

```bash
docker pull registry.cn-hangzhou.aliyuncs.com/wzh-yun/lx-doc:2.5.0

docker run -d --name lx-doc \
  -p 9222:9222 -p 8089:8089 \
  -e ARGS="--spring.profiles.active=prod --spring.config.location=classpath:/,/usr/config/lx-doc/" \
  -e MEMORY=1024m \
  -v /usr/config/lx-doc:/usr/config/lx-doc \
  -v /usr/web/html:/usr/web/html \
  -v /usr/logs/lx-doc:/usr/logs/lx-doc \
  -v /usr/attachment/lx-doc:/usr/attachment/lx-doc \
  --restart always \
  registry.cn-hangzhou.aliyuncs.com/wzh-yun/lx-doc:2.5.0
```

该镜像内部同时跑 nginx 与 java：nginx 监听 8089 提供 `/usr/web/html/lx-doc/` 并反代 9222，java 由 `run_in_docker_with_nginx.sh` 拉起。

> 标签用具体版本号。`:latest`（以及常见的手滑 `:lastest`）在该仓库通常不存在，会报 `manifest unknown`。

## 3.3 方式 B：源码构建单容器

仓库自带两个 Dockerfile：

| 文件 | 内容 | 暴露 |
|---|---|---|
| `Dockerfile` | 仅 `openjdk:8-jdk-alpine` + lx-doc.jar | 9222 |
| `Dockerfile_with_nginx` | 上面 + `apk add nginx`，入口 `run_in_docker_with_nginx.sh` | 9222、80 |

```bash
cd lx-doc
mvn -DskipTests -U clean package

docker build -f Dockerfile_with_nginx -t lx-doc:1.0 .

docker run -d --name lx-doc --restart always \
  -p 9222:9222 -p 8089:8089 \
  -v /usr/web/html:/usr/web/html \
  -v /usr/config/lx-doc:/usr/config/lx-doc \
  -v /usr/nginx/config:/usr/nginx/config \
  -v /usr/logs/lx-doc:/usr/logs/lx-doc \
  -v /usr/attachment/lx-doc:/usr/attachment/lx-doc \
  -e MEMORY=1024m \
  -e ARGS="--spring.profiles.active=prod --spring.config.location=classpath:/,/usr/config/lx-doc/ --app.name=lx-doc" \
  lx-doc:1.0
```

容器内运维：

```bash
docker exec -d lx-doc nginx -s reload -c /usr/nginx/config/nginx.conf
docker exec -d lx-doc sh /usr/app/lx-doc/run_in_docker_with_nginx.sh restart
docker logs -f lx-doc
```

注意两点：

- `--network host` 版本要求 Docker 较新；老版本用 `-p` 映射，且容器内配置里的 `127.0.0.1` 要改成宿主 IP。
- 单容器里 nginx 模板监听的是 80，映射 `8089:80` 才对；若映射 `8089:8089`，需把配置里的 `listen 80` 改成 `listen 8089`。

## 3.4 方式 C：docker compose（推荐）

目录 `deploy/docker/`：

```
deploy/docker/
├── docker-compose.yml
├── .env.example
├── Dockerfile
├── lx-doc.jar              # 从构建产物拷进来
├── nginx.conf
├── config/application-prod.yml
├── sql/doc.sql
└── data/{attachment,doc}/
```

### 编排

```yaml
services:
  mysql:
    image: mysql:8.0
    container_name: lx-mysql
    restart: always
    command:
      - --default-authentication-plugin=mysql_native_password
      - --character-set-server=utf8mb4
      - --collation-server=utf8mb4_general_ci
    environment:
      MYSQL_ROOT_PASSWORD: ${MYSQL_ROOT_PASSWORD}
      MYSQL_DATABASE: ${MYSQL_DATABASE}
      MYSQL_USER: ${MYSQL_USER}
      MYSQL_PASSWORD: ${MYSQL_PASSWORD}
      TZ: Asia/Shanghai
    volumes:
      - ./mysql-data:/var/lib/mysql
      - ./sql:/docker-entrypoint-initdb.d:ro
    healthcheck:
      test: ["CMD", "mysqladmin", "ping", "-h", "127.0.0.1", "-p${MYSQL_ROOT_PASSWORD}"]
      interval: 10s
      timeout: 5s
      retries: 12
    networks: [lx-net]

  lx-doc:
    build: .
    container_name: lx-doc
    restart: always
    depends_on:
      mysql: { condition: service_healthy }
    environment:
      MEMORY: ${MEMORY:-1024m}
      ARGS: "--spring.profiles.active=prod --spring.config.location=classpath:/,/usr/config/lx-doc/"
    volumes:
      - ./config:/usr/config/lx-doc:ro
      - ./data/attachment:/usr/attachment/lx-doc
      - ./data/doc:/usr/doc/lx-doc
      - ./logs:/usr/logs/lx-doc
    expose: ["9222"]
    networks: [lx-net]

  web:
    image: nginx:1.25-alpine
    container_name: lx-web
    restart: always
    depends_on: [lx-doc]
    ports: ["8089:8089"]
    volumes:
      - ./nginx.conf:/etc/nginx/conf.d/default.conf:ro
      - ./web-dist:/usr/share/nginx/html/lx-doc:ro
      - ./data/attachment:/usr/share/nginx/static:ro
    networks: [lx-net]

networks:
  lx-net:
    driver: bridge
```

要点：

| 要点 | 原因 |
|---|---|
| `mysql` 只 `expose`，不 `ports` | 数据库不给外部访问，容器网络内互连即可 |
| `depends_on: service_healthy` | 否则应用先起来连不上库，反复重启 |
| `--default-authentication-plugin=mysql_native_password` | 固化认证插件，避免 `Public Key Retrieval is not allowed` |
| `sql/` 挂到 `docker-entrypoint-initdb.d` | 首次启动自动建表 |
| `sql/` 下文件权限 **644** | 权限 600 时容器内 mysql(uid 999) 读不到，entrypoint **静默跳过**，库是空的 |
| `config/` 挂载 `:ro` | 配置不进镜像，改完重启容器即可 |

### 应用容器 Dockerfile

```dockerfile
FROM openjdk:8-jdk-alpine
ENV TZ=Asia/Shanghai
RUN apk add --no-cache tzdata bash curl && \
    cp /usr/share/zoneinfo/Asia/Shanghai /etc/localtime && \
    echo "Asia/Shanghai" > /etc/timezone && apk del tzdata
WORKDIR /usr/app/lx-doc
COPY lx-doc.jar /usr/app/lx-doc/lx-doc.jar
RUN mkdir -p /usr/config/lx-doc /usr/logs/lx-doc /usr/attachment/lx-doc /usr/doc/lx-doc
EXPOSE 9222
ENTRYPOINT ["sh","-c","exec java -server -Xms${MEMORY} -Xmx${MEMORY} -jar /usr/app/lx-doc/lx-doc.jar $ARGS"]
```

### nginx（compose 内）

```nginx
server {
    listen 8089;
    server_name _;
    root /usr/share/nginx/html/lx-doc;
    index index.html;
    client_max_body_size 500m;

    location / { try_files $uri $uri/ /index.html; }

    location ~ ^/(.+)/(\d+)(/)*$ {
        set $path_part $1;
        root /usr/share/nginx/html/lx-doc;
        index index.html;
        try_files $path_part $path_part/ /$path_part/index.html;
    }

    location /static/ { alias /usr/share/nginx/static/; try_files $uri $uri/ /index.html; }

    location /api {
        proxy_pass http://lx-doc:9222;      # 服务名即 DNS
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        proxy_read_timeout 120s;
    }
}
```

容器里的数据库地址写服务名，不写 `127.0.0.1`：

```yaml
spring:
  datasource:
    druid:
      url: jdbc:mysql://mysql:3306/lx_doc?useUnicode=true&characterEncoding=utf8&useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=Asia/Shanghai
      username: lxdoc
      password: ChangeMe_2026
```

### 起停

```bash
cd deploy/docker
cp .env.example .env && vim .env

docker compose config -q          # 语法校验
docker compose up -d --build
docker compose ps
docker compose logs -f lx-doc
curl -I http://127.0.0.1:8089/
```

## 3.5 两种方式怎么选

| 维度 | Linux 原生 | Docker |
|---|---|---|
| 首次部署 | 装 JDK/MySQL/nginx，步骤多 | 一条 compose，依赖全隔离 |
| 升级 | 换 jar + `systemctl restart` | `docker compose up -d --build lx-doc` |
| 排障 | 直接看进程、端口、日志文件 | 要 `docker logs` / `exec` 进容器 |
| 资源占用 | 无额外开销 | 每容器少量开销 |
| 迁移 | 重装一遍 | 拷目录 + compose up |

生产建议：**数据库和文件存储用宿主或独立实例，应用与前端用容器**，兼顾数据安全与部署效率。