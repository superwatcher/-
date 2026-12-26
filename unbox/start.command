#!/bin/zsh
# 在访达里双击就能启动服务器
cd "${0:A:h}" || exit 1
exec /usr/bin/ruby -Eutf-8:utf-8 server.rb
