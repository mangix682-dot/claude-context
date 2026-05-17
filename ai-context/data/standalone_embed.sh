#!/usr/bin/env bash

# Milvus Standalone Embedded Deployment Script
# Source: https://raw.githubusercontent.com/milvus-io/milvus/master/scripts/standalone_embed.sh
# Modification: image version pinned to v2.5.16 (2.5 latest stable, supports BM25 sparse index)
# Why v2.5.16: project SDK is @zilliz/milvus2-sdk-node@2.5.10 which uses FunctionType.BM25 +
# SPARSE_INVERTED_INDEX (Milvus 2.5+ feature). v2.4.x will silently "createIndex success" but
# fail at loadCollection with "no vector index on field: [sparse_vector]".
#
# Usage:
#   bash standalone_embed.sh start    # 启动（首次会拉镜像）
#   bash standalone_embed.sh stop     # 停止
#   bash standalone_embed.sh restart  # 重启
#   bash standalone_embed.sh delete   # 删容器 + 删 ./volumes ./*.yaml（不删自定义路径下的数据）
#
# Notes:
#   - 在脚本所在目录执行（会生成 embedEtcd.yaml / user.yaml 到 $(pwd)）
#   - 数据默认落到 $(pwd)/volumes/milvus，如需自定义：
#       sed -i 's|\$(pwd)/volumes/milvus|/your/custom/path|g' standalone_embed.sh

run_embed() {
    cat << EOF > embedEtcd.yaml
listen-client-urls: http://0.0.0.0:2379
advertise-client-urls: http://0.0.0.0:2379
quota-backend-bytes: 4294967296
auto-compaction-mode: revision
auto-compaction-retention: '1000'
EOF

    cat << EOF > user.yaml
# Extra config to override default milvus.yaml
EOF

    if [ ! -f "./embedEtcd.yaml" ]; then
        echo "embedEtcd.yaml file does not exist. Please try to create it in the current directory."
        exit 1
    fi

    if [ ! -f "./user.yaml" ]; then
        echo "user.yaml file does not exist. Please try to create it in the current directory."
        exit 1
    fi

    sudo docker run -d \
        --name milvus-standalone \
        --security-opt seccomp:unconfined \
        -e ETCD_USE_EMBED=true \
        -e ETCD_DATA_DIR=/var/lib/milvus/etcd \
        -e ETCD_CONFIG_PATH=/milvus/configs/embedEtcd.yaml \
        -e COMMON_STORAGETYPE=local \
        -e DEPLOY_MODE=STANDALONE \
        -v $(pwd)/volumes/milvus:/var/lib/milvus \
        -v $(pwd)/embedEtcd.yaml:/milvus/configs/embedEtcd.yaml \
        -v $(pwd)/user.yaml:/milvus/configs/user.yaml \
        -p 19530:19530 \
        -p 9091:9091 \
        -p 2379:2379 \
        --health-cmd="curl -f http://localhost:9091/healthz" \
        --health-interval=30s \
        --health-start-period=90s \
        --health-timeout=20s \
        --health-retries=3 \
        milvusdb/milvus:v2.5.16 \
        milvus run standalone 1> /dev/null
}

wait_for_milvus_running() {
    echo "Wait for Milvus Starting..."
    while true; do
        res=`sudo docker ps|grep milvus-standalone|grep healthy|wc -l`
        if [ $res -eq 1 ]; then
            echo "Start successfully."
            echo "To change the default Milvus configuration, add your settings to the user.yaml file and then restart the service."
            break
        fi
        sleep 1
    done
}

start() {
    res=`sudo docker ps|grep milvus-standalone|grep healthy|wc -l`
    if [ $res -eq 1 ]; then
        echo "Milvus is running."
        exit 0
    fi

    res=`sudo docker ps -a|grep milvus-standalone|wc -l`
    if [ $res -eq 1 ]; then
        sudo docker start milvus-standalone 1> /dev/null
    else
        run_embed
    fi

    if [ $? -ne 0 ]; then
        echo "Start failed."
        exit 1
    fi

    wait_for_milvus_running
}

stop() {
    sudo docker stop milvus-standalone 1> /dev/null
    if [ $? -ne 0 ]; then
        echo "Stop failed."
        exit 1
    fi
    echo "Stop successfully."
}

delete_container() {
    res=`sudo docker ps|grep milvus-standalone|wc -l`
    if [ $res -eq 1 ]; then
        echo "Please stop Milvus service before delete."
        exit 1
    fi
    sudo docker rm milvus-standalone 1> /dev/null
    if [ $? -ne 0 ]; then
        echo "Delete milvus container failed."
        exit 1
    fi
    echo "Delete milvus container successfully."
}

delete() {
    read -p "Please confirm if you'd like to proceed with the delete. This operation will delete the container and data. Confirm with 'y' for yes or 'n' for no. > " check
    if [ "$check" == "y" ] || [ "$check" == "Y" ]; then
        delete_container
        sudo rm -rf $(pwd)/volumes
        sudo rm -rf $(pwd)/embedEtcd.yaml
        sudo rm -rf $(pwd)/user.yaml
        echo "Delete successfully."
    else
        echo "Exit delete"
        exit 0
    fi
}

case $1 in
    restart) stop; start;;
    start)   start;;
    stop)    stop;;
    delete)  delete;;
    *)       echo "please use bash standalone_embed.sh restart|start|stop|delete";;
esac
