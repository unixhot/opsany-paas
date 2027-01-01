# Base Image
FROM registry.cn-beijing.aliyuncs.com/opsany/python:3.12.14-slim-bookworm
# Crate Install PATH
RUN mkdir -p /opt/opsany/logs/opsany-mcp-server && mkdir /etc/supervisord.d

# Add Code File
ADD ./src /opt/opsany/opsany-mcp-server

# Install Python Env
RUN sed -i 's/deb.debian.org/mirrors.aliyun.com/g' /etc/apt/sources.list.d/debian.sources \
    && apt-get update \
    && apt-get -y install build-essential net-tools vim supervisor openssh-client \
    && apt-get clean \
    && pip --no-cache-dir install -r /opt/opsany/opsany-mcp-server/requirements.txt -i http://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com \

#Supervisord Config
ADD supervisord.conf /etc/supervisord.conf
ADD mcp-supervisor.ini /etc/supervisord.d/mcp.ini

# Outside Port
EXPOSE 8020

#supervisord start
CMD ["supervisord", "-c", "/etc/supervisord.conf"]
