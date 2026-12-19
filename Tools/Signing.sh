# 由 build.sh 在项目根目录载入。只记录证书指纹，私钥由钥匙串管理。
bundle_id=local.qingjie.capture
identity_file=.build/apple-development.sha1

select_development_identity() {
    local candidates preferred
    candidates=$(/usr/bin/security find-identity -v -p codesigning |
        awk '$3 == "\"Apple" && $4 == "Development:" {print toupper($2)}' | sort -u)
    preferred="${QJ_SIGNING_ID:-}"
    if [[ -z "$preferred" && -s "$identity_file" ]]; then
        preferred=$(cat "$identity_file")
    fi
    if [[ -z "$candidates" ]]; then
        echo "未找到可用的 Apple Development 证书。请先在 Xcode 的账户设置中创建开发证书。原应用不变。" >&2
        return 1
    fi
    if [[ -z "$preferred" ]]; then
        if [[ $(printf '%s\n' "$candidates" | wc -l) -gt 1 ]]; then
            echo "有多张开发证书。请用 QJ_SIGNING_ID 指定所需证书的 SHA-1 指纹。" >&2
            return 1
        fi
        preferred=$candidates
    fi
    preferred=$(printf '%s' "$preferred" | tr '[:lower:]' '[:upper:]')
    if [[ ! "$preferred" =~ ^[0-9A-F]{40}$ ]] || ! grep -Fxq "$preferred" <<< "$candidates"; then
        echo "选定的开发证书已不可用。请检查证书和私钥，或设置 QJ_SIGNING_ID 指向续期后的证书。" >&2
        return 1
    fi
    printf '%s\n' "$preferred"
}

sign_development_app() {
    local app=$1 identity=$2
    /usr/bin/codesign --force --sign "$identity" --identifier "$bundle_id" "$app"
    /usr/bin/codesign --verify --strict -R="identifier \"$bundle_id\" and anchor apple generic" "$app"
}

# 使用系统生成的 designated requirement，不放松身份约束，也不只比较 Team ID。
check_signature_pair() {
    local a=$1 b=$2 reference target requirement
    for reference in "$a" "$b"; do
        if [[ "$reference" == "$a" ]]; then target=$b; else target=$a; fi
        requirement=$(/usr/bin/codesign -d -r- "$reference" 2>&1 |
            sed -nE 's/^(# )?designated => //p') || return 1
        if [[ -z "$requirement" ]] || ! /usr/bin/codesign --verify --strict -R="$requirement" "$target"; then
            echo "两版应用的签名身份不兼容，停止更新。" >&2
            return 1
        fi
    done
    echo "两版签名身份双向校验通过"
}
