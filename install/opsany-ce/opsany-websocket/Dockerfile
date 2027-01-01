# Base Image
FROM registry.cn-beijing.aliyuncs.com/opsany/python:3.12.14-slim-bookworm

# Install PATH
RUN mkdir -p /opt/opsany/logs && mkdir /etc/supervisord.d

# Add File
ADD ./websocket /opt/opsany/websocket

# Install Gcc
RUN sed -i 's/deb.debian.org/mirrors.aliyun.com/g' /etc/apt/sources.list.d/debian.sources \
    && sed -i 's/security.debian.org/mirrors.aliyun.com/g' /etc/apt/sources.list.d/debian.sources \
    && sed -i 's/^Components: main$/Components: main contrib non-free non-free-firmware/' /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get -y install build-essential libmariadb-dev net-tools telnet iputils-ping openssh-client vim procps lsof \
    && apt-get clean \
    && echo '    StrictHostKeyChecking no' >> /etc/ssh/ssh_config && \ 
    pip --no-cache-dir install supervisor -i http://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com && \
    pip --no-cache-dir install -r /opt/opsany/websocket/requirements.txt -i http://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com

ENV TZ="Asia/Shanghai"
#Supervisord config
ADD supervisord.conf /etc/supervisord.conf
ADD websocket.ini /etc/supervisord.d/websocket.ini

# Outside Port
EXPOSE 8004

#supervisord start
CMD ["supervisord", "-c", "/etc/supervisord.conf"]
