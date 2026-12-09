# lx-doc 部署与运维

[lx-doc（理想文档）](https://github.com/wanglin2/lx-doc) 的私有化部署手册：一套覆盖 **Linux 服务器原生安装（jar + systemd + nginx）** 与 **Docker 全容器化安装** 的实践记录。

本仓库不是 lx-doc 源码的镜像，而是围绕它的部署工程：目录组织、样例配置、验证清单，以及我们在真实环境里踩过的坑。

## 架构

```
浏览器
  │
  ▼
nginx（8089，前端静态资源 + /api 反向代理）
  │                              │
  │ /api、/static                │ /
  ▼                              ▼
lx-doc.jar（Spring Boot，9222）   lx-doc-web-dist（Vue 多子应用）
  │
  ├── MySQL 8.0（库 lx_doc）
  └── 本地文件存储（附件/文档）
```

| 组件 | 默认端口 | 说明 |
|---|---|---|
| lx-doc 后端 | 9222 | Spring Boot 单 jar，`context-path` 为空 |
| 前端 nginx | 8089 | 托管 Vue 打包产物，`/api`、`/static` 反代后端 |
| MySQL | 3306 | 库名 `lx_doc`，业务账号 `lxdoc` |

## 两种部署方式

| 方式 | 适用场景 | 文档 |
|---|---|---|
| **Linux 服务器安装** | 已有主机、要求进程可观测、直接操作机器 | [docs/02-Linux服务器安装.md](docs/02-Linux服务器安装.md) |
| **Docker 安装** | 快速复现、环境隔离、一条命令起停 | [docs/03-Docker安装.md](docs/03-Docker安装.md) |

两种方式的前端产物、后端配置、数据库结构完全一致，只是运行载体不同。

## 目录

```
docs/
  01-项目与架构.md          组件、端口、配置加载顺序
  02-Linux服务器安装.md     JDK/Maven 构建、MySQL 初始化、systemd、nginx
  03-Docker安装.md          官方镜像 / 源码构建 / docker compose 三容器
  04-反向代理与访问入口.md  8089 站点、/api 与子路由规则
  05-验证清单.md            上线自检（页面、登录、附件、接口）
  06-故障排查.md            真实案例：403/500、端口不监听、重启失效
  07-升级与备份.md          滚动升级、回滚、数据备份
deploy/
  config/application-prod.yml.example
  systemd/lx-doc.service
  nginx/lx-doc.conf
  docker/Dockerfile  docker-compose.yml  nginx.conf  .env.example
```

## 快速开始（Linux 原生）

```bash
# 1. 建库
mysql -uroot -p -e "CREATE DATABASE lx_doc DEFAULT CHARSET utf8mb4;"
mysql -uroot -p lx_doc < doc.sql

# 2. 放配置
mkdir -p /home/ap/yun/lx-doc-app/config
cp deploy/config/application-prod.yml.example /home/ap/yun/lx-doc-app/config/application-prod.yml
vim /home/ap/yun/lx-doc-app/config/application-prod.yml   # 改数据库账号密码

# 3. 起服务
cp deploy/systemd/lx-doc.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now lx-doc

# 4. 起前端
cp deploy/nginx/lx-doc.conf /etc/nginx/conf.d/   # 或编译版 nginx 的 conf 目录
nginx -t && systemctl reload nginx
```

## 快速开始（Docker）

```bash
cd deploy/docker
cp .env.example .env      # 改密码
docker compose up -d --build
curl -I http://127.0.0.1:8089/
```

## 约定

- 手册里的主机名、IP、路径按实际环境替换；示例用 `192.168.7.130`。
- 所有密码一律写成占位符，真实配置放 `.env` 或 `application-prod.yml`，两者都不进版本库。
- 命令默认以 `root` 执行，非 root 场景自行加 `sudo`。

## 相关链接

- 源码：https://github.com/wanglin2/lx-doc
- 官方文档站：https://wanglin2.github.io/lx-doc-site/