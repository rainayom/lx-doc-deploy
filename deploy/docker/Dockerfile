# lx-doc 应用镜像
# 构建前：mvn -DskipTests -U clean package
#         cp lx-core/target/lx-doc.jar deploy/docker/lx-doc.jar
# 构建：  docker build -t lx-doc:2.5.0 .

FROM openjdk:8-jdk-alpine

ENV TZ=Asia/Shanghai
ENV MEMORY=1024m

RUN apk add --no-cache tzdata bash curl \
 && cp /usr/share/zoneinfo/Asia/Shanghai /etc/localtime \
 && echo "Asia/Shanghai" > /etc/timezone \
 && apk del tzdata

WORKDIR /usr/app/lx-doc

COPY lx-doc.jar /usr/app/lx-doc/lx-doc.jar

RUN mkdir -p /usr/config/lx-doc /usr/logs/lx-doc /usr/attachment/lx-doc /usr/doc/lx-doc

EXPOSE 9222

# 健康检查：根路径返回 404 也算活着（无可用端点）；用 TCP 连通判断更稳
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9222/ | grep -qE '^(200|404|401|403)$' || exit 1

ENTRYPOINT ["sh","-c","exec java -server -Xms${MEMORY} -Xmx${MEMORY} -jar /usr/app/lx-doc/lx-doc.jar $ARGS"]