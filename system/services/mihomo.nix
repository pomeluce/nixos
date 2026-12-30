{
  pkgs,
  config,
  lib,
  ...
}:
{
  config = lib.mkIf config.mo.system.mihomo {
    networking.firewall = {
      allowedTCPPorts = [ 7890 ];
      trustedInterfaces = [
        "tun*"
        "Meta"
      ];
    };

    services.mihomo = {
      enable = true;
      tunMode = true;
      webui = pkgs.metacubexd;
      configFile = config.sops.templates."mihomo.yaml".path;
    };

    sops.templates."mihomo.yaml".content = ''
      proxy-providers:
        flower:
          type: http
          proxy: DIRECT
          interval: 36000
          url: "${config.sops.placeholder.MIHOMO_PROVIDER}"
          path: ./proxy_provider/flower.yaml
          health-check:
            enable: true
            url: https://cp.cloudflare.com
            interval: 300
            timeout: 1000
            tolerance: 100
          override:
            udp: true

      rule-providers:
        # anti-AD, can remove if had mistake
        # https://github.com/privacy-protection-tools/anti-AD
        anti-AD:
          type: http
          behavior: domain
          format: yaml
          path: ./rule_provider/anti-AD.yaml
          url: "https://raw.githubusercontent.com/privacy-protection-tools/anti-AD/master/anti-ad-clash.yaml?"
          interval: 6000
        anti-AD-white:
          type: http
          behavior: domain
          format: yaml
          path: ./rule_provider/anti-AD-white.yaml
          url: "https://raw.githubusercontent.com/privacy-protection-tools/dead-horse/master/anti-ad-white-for-clash.yaml?"
          interval: 6000

      mode: rule
      ipv6: true
      log-level: info
      allow-lan: true
      mixed-port: 7890
      unified-delay: true
      external-controller: 127.0.0.1:9090
      external-ui: ui

      geodata-mode: true
      geox-url:
        geoip: "https://hub.gitmirror.com/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat"
        geosite: "https://hub.gitmirror.com/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat"
        mmdb: "https://hub.gitmirror.com/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb"

      # default: strict
      find-process-mode: strict

      # set it to bigger number to reduce the power consumption issue on mobile devices
      # https://github.com/vernesong/OpenClash/issues/2614
      keep-alive-interval: 1800

      # 全局客户端指纹
      client-fingerprint: random # 随机指纹

      # 缓存
      profile:
        store-selected: true
        store-fake-ip: true

      # 域名嗅探
      sniffer:
        enable: true
        sniff:
          TLS:
            ports: [443, 8443]
          HTTP:
            ports: [80, 8080-8880]
            override-destination: true

      tun:
        enable: true
        stack: mixed # 'gvisor' 'system' 'mixted'
        dns-hijack:
          - "any:53"
          - "tcp://any:53"
        auto-route: true
        auto-redirect: true
        auto-detect-interface: true
        strict-route: true
        mtu: 1500
        route-exclude-address:
          - 100.64.0.0/10
          - fd7a:115c:a1e0::/48

      dns:
        enable: true
        ipv6: true
        respect-rules: true
        enhanced-mode: fake-ip
        fake-ip-filter:
          - "*"
          - "+.lan"
          - "+.local"
          - "+.market.xiaomi.com"
        default-nameserver:
          - "https://223.5.5.5/dns-query#DIRECT"
          - "https://223.6.6.6/dns-query#DIRECT"
          - "https://1.12.12.12/dns-query#DIRECT"
        nameserver:
          - "https://doh.pub/dns-query#DIRECT"
          - "https://dns.alidns.com/dns-query#DIRECT"
        proxy-server-nameserver:
          - "https://doh.pub/dns-query#DIRECT"
          - "https://dns.alidns.com/dns-query#DIRECT"
        # Keep subscription hostname resolution independent of proxy routing.
        direct-nameserver:
          - "https://doh.pub/dns-query#DIRECT"
          - "https://dns.alidns.com/dns-query#DIRECT"
        direct-nameserver-follow-policy: false
        nameserver-policy:
          "geosite:cn,private":
            - https://doh.pub/dns-query
            - https://dns.alidns.com/dns-query
          "geosite:geolocation-!cn":
            - "https://dns.cloudflare.com/dns-query"
            - "https://dns.google/dns-query"

      proxies:
        # - name: "WARP"
        #   type: wireguard
        #   server: engage.cloudflareclient.com
        #   port: 2408
        #   ip: "172.16.0.2/32"
        #   ipv6: "2606::1/128"        # 自行替换
        #   private-key: "private-key" # 自行替换
        #   public-key: "public-key"   # 自行替换
        #   udp: true
        #   reserved: "abba"           # 自行替换
        #   mtu: 1280
        #   dialer-proxy: "WARP前置"
        #   remote-dns-resolve: true
        #   dns:
        #     - https://dns.cloudflare.com/dns-query

      proxy-groups:
        # 使用 WARP 的用户需要手动在下方的 proxies 字段内添加 WARP
        # 例如 [WARP, all, Proxies, hongkong, taiwan, japan, singapore, USA, Region, DIRECT],
        - name: Proxies
          type: select
          use:
          - flower
        - name: Manual
          type: select
          proxies:
          - All
          - Proxies
          - HongKong
          - Taiwan
          - Japan
          - Singapore
          - USA
          - Region
          - DIRECT
        - name: DNS
          type: select
          proxies:
          - Proxies
          - Manual
          - HongKong
          - Taiwan
          - Japan
          - Singapore
          - USA
          - Region
          - All
          - DIRECT
        # WARP 配置链式出站
        # - name: WARP前置
          # type: select
          # proxies:
          # - Proxies
          # - select
          # - hongkong
          # - taiwan
          # - japan
          # - singapore
          # - USA
          # - Region
          # - all
          # - DIRECT
          # exclude-type: "wireguard"

        - name: ADBlock
          type: select
          proxies:
          - REJECT
          - DIRECT
          - Manual

        - name: AI
          type: select
          proxies:
          - Proxies
          - Singapore
          - Taiwan
          - Japan
          - USA
          - France
          - Germany
          - Korea
          - Canada
          - Ireland
          - SA
          - Netherlands
          use:
          - flower
          filter: "S1|S2"
        - name: Steam
          type: url-test
          proxies:
          - Proxies
          use:
          - flower
          filter: "D1"
        - name: Netflix
          type: url-test
          proxies:
          - Taiwan
          - Singapore
          - Japan
          - USA
          use:
          - flower
        - name: Video
          type: url-test
          proxies:
          - HongKong
          - Netflix
          - Taiwan
          - Singapore
          - Japan
          - USA
          use:
          - flower
          filter: "US|TW|SG|JA|HK|D1"
        - name: Universal
          type: select
          proxies:
          - Proxies
          - Manual
          - HongKong
          - Taiwan
          - Japan
          - Singapore
          - USA
          - Region
          - All
          - DIRECT
        - name: Local
          type: select
          proxies:
          - DIRECT
          - Manual
          - Proxies
          - HongKong
          - Taiwan
          - Japan
          - Singapore
          - USA
        # continent
        - name: Asia
          type: url-test
          use:
          - flower
          filter: "(?i)亚|asia"

        # region
        - name: HongKong
          type: url-test
          use:
          - flower
          filter: "(?i)港|hk|hongkong|hong kong"
        - name: Taiwan
          type: url-test
          use:
          - flower
          filter: "(?i)台|tw|taiwan"
        - name: Japan
          type: url-test
          use:
          - flower
          filter: "(?i)japan|jp"
        - name: USA
          type: url-test
          use:
          - flower
          filter: "(?i)美|unitedstates|united states"
        - name: UK
          type: url-test
          use:
          - flower
          filter: "(?i)英|uk|unitedkingdom|united kingdom"
        - name: Korea
          type: url-test
          use:
          - flower
          filter: "(?i)韩|korea"
        - name: Canada
          type: url-test
          use:
          - flower
          filter: "(?i)加|canada"
        - name: Germany
          type: url-test
          use:
          - flower
          filter: "(?i)德|de|germany"
        - name: Russia
          type: url-test
          use:
          - flower
          filter: "(?i)俄|russia"
        - name: Ireland
          type: url-test
          use:
          - flower
          filter: "(?i)爱|ireland"
        - name: SA
          type: url-test
          use:
          - flower
          filter: "(?i)非|sa|south africa"
        - name: Netherlands
          type: url-test
          use:
          - flower
          filter: "(?i)荷|nl|netherlands"
        - name: France
          type: url-test
          use:
          - flower
          filter: "(?i)法|fr|france"
        - name: Singapore
          type: url-test
          use:
          - flower
          filter: "(?i)(新|sg|singapore)"
        - name: Region
          type: url-test
          use:
          - flower
          filter: "(?i)^(?!.*(?:🇭🇰|🇯🇵|🇺🇸|🇸🇬|🇨🇳|港|hk|hongkong|台|tw|taiwan|日|jp|japan|新|sg|singapore|美|us|unitedstates|英|uk|unitedkingdom)).*"
        - name: All
          type: url-test
          use:
          - flower


      rules:
        - GEOSITE,private,DIRECT,no-resolve
        - GEOIP,private,DIRECT,no-resolve
        # tailscale
        - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve
        - IP-CIDR6,fd7a:115c:a1e0::/48,DIRECT,no-resolve
        # 若需禁用 QUIC 请取消注释 QUIC 两条规则
        # 防止 YouTube 等使用 QUIC 导致速度不佳, 禁用 443 端口 UDP 流量（不包括国内）
        # - AND,(AND,(DST-PORT,443),(NETWORK,UDP)),(NOT,((GEOSITE,cn))),REJECT # quic
        - AND,((RULE-SET,anti-AD),(NOT,((RULE-SET,anti-AD-white)))),ADBlock # 感谢 Telegram @nextyahooquery 提供的建议
        # - GEOSITE,biliintl,Video
        # - GEOSITE,bilibili,Video

        - GEOSITE,openai,AI
        - GEOSITE,anthropic,AI
        - GEOSITE,x,AI
        - GEOSITE,xai,AI
        - DOMAIN-SUFFIX,claude.ai,AI
        - DOMAIN-SUFFIX,claudeusercontent.com,AI
        - GEOSITE,apple-cn,Universal
        - GEOSITE,apple,Universal
        - GEOSITE,ehentai,Universal
        - GEOSITE,github,Universal
        - GEOSITE,twitter,Universal
        - GEOSITE,youtube,Universal
        - GEOSITE,google-cn,Universal # Google CN 不走代理会导致hongkong等地区节点 Play Store 异常
        - GEOSITE,google,Universal
        - DOMAIN-SUFFIX,reddit.com,Singapore
        - GEOSITE,telegram,Universal
        - GEOSITE,netflix,Netflix
        - GEOSITE,bahamut,Universal
        - GEOSITE,spotify,Universal
        - GEOSITE,pixiv,Universal
        - GEOSITE,steam@cn,DIRECT
        - GEOSITE,steam,Steam
        - GEOSITE,onedrive,Universal
        - GEOSITE,microsoft,Universal
        - GEOSITE,geolocation-!cn,Universal
        # - AND,(AND,(DST-PORT,443),(NETWORK,UDP)),(NOT,((GEOIP,CN))),REJECT # quic
        - GEOIP,google,Universal
        - GEOIP,netflix,Netflix
        - GEOIP,telegram,Universal
        - GEOIP,twitter,Universal
        - GEOSITE,CN,Local
        - GEOIP,CN,Local
        - MATCH,Universal
    '';
  };
}
