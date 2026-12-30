#!/system/bin/sh
set -e

CMD="$1"
ARG="$2"

BIN_DIR="$(cd "${0%/*}" 2>/dev/null && pwd || echo "${0%/*}")"
MOD_DIR="$(cd "${BIN_DIR}/.." 2>/dev/null && pwd || echo "${BIN_DIR}/..")"
MOD_PROP="${MOD_DIR}/module.prop"
PACK_BIN="${BIN_DIR}/skyward-pack"
DEFAULT_KIT_URL="https://github.com/fenta4333/skyward_helper/releases/download/v1.3.2/skyward-kit.zip"
DEFAULT_KIT_SHA256="840510f671fca5e4e64fb9a598188d118c154bca3fd8cce203992753211dbc8b"
MISC="/dev/block/by-name/misc"
BACKUP_DIR="/sdcard/Download/SkywardBackups"
PATCHED_DIR="/sdcard/Download/SkywardPatched"
LOG_DIR="/sdcard/Download/SkywardLogs"
SFILE="/metadata/skyward/settings.json"
WP_FILE="/metadata/skyward/wallpaper.png"

write_bcb() {
    command_str="$1"
    recovery_body="$2"
    tmp="/data/local/tmp/skyward_bcb.bin"
    {
        printf '%s' "$command_str" | dd bs=32 count=1 conv=sync 2>/dev/null
        dd if=/dev/zero bs=32 count=1 2>/dev/null
        printf '%s' "$recovery_body" | dd bs=768 count=1 conv=sync 2>/dev/null
        dd if=/dev/zero bs=1216 count=1 2>/dev/null
    } > "$tmp"
    dd if="$tmp" of="$MISC" bs=2048 count=1 conv=notrunc 2>/dev/null
    rm -f "$tmp"
    sync
}

is_bool01() {
    [ "$1" = "0" ] || [ "$1" = "1" ]
}

# Check whether a raw recovery/vendor_boot block device holds a Skyward image.
part_has_skyward() {
    part="$1"
    [ -e "$part" ] || return 1
    grep_flag="-Fq"
    printf 'x\n' | grep -aFq x 2>/dev/null && grep_flag="-aFq"
    dd if="$part" bs=1048576 2>/dev/null | LC_ALL=C tr '\000' '\012' | grep $grep_flag -e "skyward-pack" -e "skyward/device.toml"
}

# Detect Skyward Recovery in the active slot (or report if only in the other slot).
# Outputs: "1|<part>" or "0|other:<part>" or "0|none"
detect_skyward_rec() {
    slot="$(getprop ro.boot.slot_suffix 2>/dev/null)"
    for base in vendor_boot recovery; do
        p="/dev/block/by-name/${base}${slot}"
        if part_has_skyward "$p"; then
            echo "1|${base}${slot}"
            return 0
        fi
    done
    if [ -n "$slot" ]; then
        other="_a"
        [ "$slot" = "_a" ] && other="_b"
        for base in vendor_boot recovery; do
            p="/dev/block/by-name/${base}${other}"
            if part_has_skyward "$p"; then
                echo "0|other:${base}${other}"
                return 0
            fi
        done
    fi
    echo "0|none"
}

# Verify header, size, optional Skyward signature, auto-backup existing partition,
# flash image, and read back SHA-256 to verify.
write_boot_partition() {
    img="$1"
    require_skyward="$2"
    reuse_bk="${3:-}"
    if [ ! -f "$img" ]; then
        echo "镜像文件不存在: $img" >&2
        exit 1
    fi
    magic="$(dd if="$img" bs=8 count=1 2>/dev/null | LC_ALL=C tr -cd 'A-Za-z0-9!')"
    case "$magic" in
        VNDRBOOT*) base="vendor_boot" ;;
        ANDROID!*) base="recovery" ;;
        *)
            echo "无效镜像头 ($magic): 必须是 vendor_boot (VNDRBOOT) 或 recovery (ANDROID!) 镜像" >&2
            exit 1
            ;;
    esac
    slot="$(getprop ro.boot.slot_suffix 2>/dev/null)"
    target="/dev/block/by-name/${base}${slot}"
    if [ ! -e "$target" ]; then
        echo "未找到目标分区: $target" >&2
        exit 1
    fi
    img_sz="$(wc -c < "$img" 2>/dev/null || echo 0)"
    if [ "$img_sz" -lt 1048576 ]; then
        echo "镜像体积异常过小: ${img_sz} 字节" >&2
        exit 1
    fi
    if command -v blockdev >/dev/null 2>&1; then
        part_sz="$(blockdev --getsize64 "$target" 2>/dev/null || echo 0)"
        if [ "$part_sz" -gt 0 ] && [ "$img_sz" -gt "$part_sz" ]; then
            echo "镜像大小 (${img_sz}) 超过分区 ${base}${slot} 容量 (${part_sz})" >&2
            exit 1
        fi
    fi
    if [ "$require_skyward" = "1" ] && ! part_has_skyward "$img"; then
        echo "校验失败: 该镜像不是 Skyward Recovery（未检测到 skyward-pack / skyward/device.toml），已阻止刷入" >&2
        exit 1
    fi
    if [ -n "$reuse_bk" ] && [ -f "$reuse_bk" ]; then
        bk="$reuse_bk"
    else
        mkdir -p "$BACKUP_DIR"
        ts="$(date +%Y%m%d-%H%M%S)"
        bk="${BACKUP_DIR}/pre_${base}${slot}-${ts}.img"
        dd if="$target" of="$bk" bs=1048576 2>/dev/null
        sync
    fi
    src_sha="$(sha256sum "$img" | awk '{print $1}')"
    dd if="$img" of="$target" bs=1048576 2>/dev/null
    sync
    if [ $((img_sz % 4096)) -eq 0 ]; then
        blks=$((img_sz / 4096))
        read_sha="$(dd if="$target" bs=4096 count="$blks" 2>/dev/null | sha256sum | awk '{print $1}')"
    else
        read_sha="$(head -c "$img_sz" "$target" 2>/dev/null | sha256sum | awk '{print $1}')"
    fi
    if [ "$src_sha" != "$read_sha" ]; then
        echo "回读校验失败! 源文件=$src_sha 分区=$read_sha（原镜像已备份在 $bk）" >&2
        exit 1
    fi
    if [ "$require_skyward" = "1" ] && ! part_has_skyward "$target"; then
        echo "写入后签名校验失败，请检查槽位状态（原镜像已备份在 $bk）" >&2
        exit 1
    fi
    echo "FLASH_OK|${base}${slot}|${src_sha}|${bk}"
}

fetch_url() {
    url="$1"
    out="$2"
    want_sha="${3:-}"
    if [ -x "$PACK_BIN" ]; then
        if [ -n "$want_sha" ]; then
            "$PACK_BIN" fetch --url "$url" --out "$out" --sha256 "$want_sha"
        else
            "$PACK_BIN" fetch --url "$url" --out "$out"
        fi
        return $?
    fi
    if command -v curl >/dev/null 2>&1; then
        curl -fSL -o "$out" "$url"
        if [ -n "$want_sha" ]; then
            got="$(sha256sum "$out" | awk '{print $1}')"
            [ "$got" = "$want_sha" ] || { rm -f "$out"; echo "SHA-256 校验失败: $got != $want_sha" >&2; return 1; }
        fi
        return 0
    fi
    echo "未找到内置 skyward-pack 或 curl，无法下载: $url" >&2
    return 1
}

find_device_toml() {
    dev_dir="$1"
    want_code="${2:-}"
    if [ -n "$want_code" ] && [ -f "$dev_dir/${want_code}.toml" ]; then
        echo "$dev_dir/${want_code}.toml"
        return 0
    fi
    for prop in ro.product.device ro.product.vendor.device ro.build.product ro.product.odm.device ro.oppo.product.device; do
        val="$(getprop "$prop" 2>/dev/null || true)"
        if [ -n "$val" ] && [ -f "$dev_dir/${val}.toml" ]; then
            echo "$dev_dir/${val}.toml"
            return 0
        fi
    done
    model="$(getprop ro.product.model 2>/dev/null || true)"
    if [ -n "$model" ]; then
        for f in "$dev_dir"/*.toml; do
            [ -f "$f" ] || continue
            if grep -Fq "model = \"${model}\"" "$f"; then
                echo "$f"
                return 0
            fi
        done
    fi
    return 1
}

flash_zip_or_img() {
    pkg="$1"
    [ -f "$pkg" ] || { echo "文件不存在: $pkg" >&2; exit 1; }
    magic4="$(dd if="$pkg" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
    if [ "$magic4" = "504b0304" ]; then
        img_entry="$(unzip -l "$pkg" 2>/dev/null | awk '/\.img$/ { if ($NF ~ /(skyward|vendor_boot|recovery)/) { f=$NF; exit } if (!f) f=$NF } END { if (f) print f }')"
        if [ -z "$img_entry" ]; then
            echo "压缩包内未找到 .img 镜像文件: $pkg" >&2
            exit 1
        fi
        tmp_img="/data/local/tmp/skyward_rec_flash.img"
        rm -f "$tmp_img"
        unzip -p "$pkg" "$img_entry" > "$tmp_img"
        rc=0
        write_boot_partition "$tmp_img" 1 || rc=$?
        rm -f "$tmp_img"
        exit $rc
    else
        write_boot_partition "$pkg" 1
    fi
}

# Verify /metadata has at least (needed_bytes + 4 MiB) free space
check_metadata_space() {
    need_bytes="$1"
    avail_kb="$(df -k /metadata 2>/dev/null | awk 'NR==2 {print $4}')"
    [ -n "$avail_kb" ] || return 0
    need_kb=$(( (need_bytes + 1023) / 1024 + 4096 ))
    if [ "$avail_kb" -lt "$need_kb" ]; then
        echo "/metadata 剩余空间不足: 可用 ${avail_kb}KB，需要至少 ${need_kb}KB（含 4MB 安全余量）" >&2
        return 1
    fi
    return 0
}

# Read current theme fields from settings.json using POSIX awk:
# outputs: tid|lg|am|dim|rad|cw|dark
read_theme_cfg() {
    if [ ! -f "$SFILE" ]; then
        echo "dark|0|0|0.45|20|0|true"
        return
    fi
    awk '
    BEGIN { tid=""; lg=0; am=0; dim="0.45"; rad="20"; cw=0; dark="true"; in_t=0 }
    /"dark"[[:space:]]*:/ { if ($0 ~ /true/) dark="true"; else if ($0 ~ /false/) dark="false" }
    /"theme"[[:space:]]*:/ { in_t=1 }
    in_t && /"theme_id"[[:space:]]*:/ {
        s=$0; sub(/.*"theme_id"[[:space:]]*:[[:space:]]*"/, "", s); sub(/".*/, "", s); tid=s
    }
    in_t && /"liquid_glass"[[:space:]]*:/ { lg = ($0 ~ /true/) ? 1 : 0 }
    in_t && /"amoled"[[:space:]]*:/ { am = ($0 ~ /true/) ? 1 : 0 }
    in_t && /"custom_wallpaper"[[:space:]]*:/ { cw = ($0 ~ /true/) ? 1 : 0 }
    in_t && /"wallpaper_dim"[[:space:]]*:/ {
        s=$0; sub(/.*"wallpaper_dim"[[:space:]]*:[[:space:]]*/, "", s); sub(/[^0-9.].*/, "", s); if (s != "") dim=s
    }
    in_t && /"card_radius_dp"[[:space:]]*:/ {
        s=$0; sub(/.*"card_radius_dp"[[:space:]]*:[[:space:]]*/, "", s); sub(/[^0-9.].*/, "", s); if (s != "") rad=s
    }
    in_t && /\}/ { in_t=0 }
    END {
        if (tid == "") tid = (dark == "true" ? "dark" : "light")
        printf "%s|%d|%d|%s|%s|%d|%s\n", tid, lg, am, dim, rad, cw, dark
    }
    ' "$SFILE"
}

# Atomically update "dark" and "theme" block in settings.json while preserving all other keys.
write_theme_cfg() {
    new_tid="$1"
    new_lg="$2"
    new_am="$3"
    new_dim="$4"
    new_rad="$5"
    new_cw="$6"
    new_dark="$7"

    mkdir -p /metadata/skyward
    tmp="${SFILE}.new"
    lg_b="false"; [ "$new_lg" = "1" ] && lg_b="true"
    am_b="false"; [ "$new_am" = "1" ] && am_b="true"
    cw_b="false"; [ "$new_cw" = "1" ] && cw_b="true"

    if [ ! -f "$SFILE" ]; then
        cat > "$tmp" <<EOF
{
  "dark": $new_dark,
  "theme": {
    "theme_id": "$new_tid",
    "amoled": $am_b,
    "liquid_glass": $lg_b,
    "custom_wallpaper": $cw_b,
    "card_radius_dp": $new_rad,
    "wallpaper_dim": $new_dim
  }
}
EOF
    else
        awk -v tid="$new_tid" -v am="$am_b" -v lg="$lg_b" -v cw="$cw_b" -v rad="$new_rad" -v dim="$new_dim" -v dk="$new_dark" '
        BEGIN { skip=0 }
        {
            if (skip) {
                if ($0 ~ /\}/) {
                    skip=0
                    if ($0 ~ /,[[:space:]]*$/) print "  },"
                    else print "  }"
                }
                next
            }
            if ($0 ~ /"dark"[[:space:]]*:/) {
                sub(/:[[:space:]]*(true|false)/, ": " dk)
                print
                next
            }
            if ($0 ~ /"theme"[[:space:]]*:/) {
                skip=1
                printf "  \"theme\": {\n"
                printf "    \"theme_id\": \"%s\",\n", tid
                printf "    \"amoled\": %s,\n", am
                printf "    \"liquid_glass\": %s,\n", lg
                printf "    \"custom_wallpaper\": %s,\n", cw
                printf "    \"card_radius_dp\": %s,\n", rad
                printf "    \"wallpaper_dim\": %s\n", dim
                if ($0 ~ /\},[[:space:]]*$/) {
                    printf "  },\n"
                    skip=0
                } else if ($0 ~ /\}[[:space:]]*$/) {
                    printf "  }\n"
                    skip=0
                }
                next
            }
            print
        }
        ' "$SFILE" > "$tmp"
        # If the closing brace of "theme" had a trailing comma originally, preserve valid JSON by checking:
        if ! grep -q '"theme"' "$tmp"; then
            # Fallback if settings.json had no "theme" key at all
            awk -v tid="$new_tid" -v am="$am_b" -v lg="$lg_b" -v cw="$cw_b" -v rad="$new_rad" -v dim="$new_dim" -v dk="$new_dark" '
            { lines[NR] = $0 }
            END {
                for (i = 1; i < NR; i++) {
                    if (lines[i] ~ /"dark"[[:space:]]*:/) sub(/:[[:space:]]*(true|false)/, ": " dk, lines[i])
                    if (i == NR - 1 && lines[i] !~ /,[[:space:]]*$/) lines[i] = lines[i] ","
                    print lines[i]
                }
                printf "  \"theme\": {\n    \"theme_id\": \"%s\",\n    \"amoled\": %s,\n    \"liquid_glass\": %s,\n    \"custom_wallpaper\": %s,\n    \"card_radius_dp\": %s,\n    \"wallpaper_dim\": %s\n  }\n}\n", tid, am, lg, cw, rad, dim
            }
            ' "$SFILE" > "$tmp"
        else
            # Ensure comma after "theme": { ... } if followed by another key
            awk '
            { lines[NR] = $0 }
            END {
                for (i = 1; i <= NR; i++) {
                    if (lines[i] == "  }" && i < NR && lines[i+1] ~ /^[[:space:]]*"/) {
                        print "  },"
                    } else {
                        print lines[i]
                    }
                }
            }
            ' "$tmp" > "${tmp}.2" && mv "${tmp}.2" "$tmp"
        fi
    fi

    # Verify written file is non-empty, contains theme block, and has balanced braces
    if [ ! -s "$tmp" ] || ! grep -q '"liquid_glass"' "$tmp" || ! awk '{ for (i=1; i<=length($0); i++) { c=substr($0,i,1); if (c=="{") d++; else if (c=="}") d-- } } END { exit (d != 0) }' "$tmp"; then
        rm -f "$tmp"
        echo "校验失败: 生成的 settings.json 大括号不匹配或无效" >&2
        exit 1
    fi
    mv -f "$tmp" "$SFILE"
    chmod 600 "$SFILE"
    sync
}

case "$CMD" in
    verify_rec)
        rec_state="$(detect_skyward_rec)"
        case "$rec_state" in
            1\|*)
                echo "已检测到 Skyward Recovery (${rec_state#1|})"
                exit 0
                ;;
            0\|other:*)
                echo "当前槽位未安装 Skyward Recovery，仅在另一槽位 (${rec_state#0|other:}) 检测到" >&2
                exit 1
                ;;
            *)
                echo "当前槽位及备用槽位均未检测到 Skyward Recovery 签名 (skyward-pack / skyward/device.toml)" >&2
                exit 1
                ;;
        esac
        ;;
    status)
        slot="$(getprop ro.boot.slot_suffix)"
        model="$(getprop ro.product.model)"
        device="$(getprop ro.product.device)"
        sdk="$(getprop ro.build.version.sdk)"
        kernel="$(uname -r)"
        rec_state="$(detect_skyward_rec)"
        mod_ver="$(grep -m1 '^version=' "$MOD_PROP" 2>/dev/null | cut -d= -f2-)"
        mod_code="$(grep -m1 '^versionCode=' "$MOD_PROP" 2>/dev/null | cut -d= -f2-)"
        printf 'MODEL=%s\nDEVICE=%s\nSLOT=%s\nSDK=%s\nKERNEL=%s\nREC_INSTALLED=%s\nMOD_VERSION=%s\nMOD_VERSION_CODE=%s\n' \
            "$model" "$device" "$slot" "$sdk" "$kernel" "$rec_state" "$mod_ver" "$mod_code"
        if [ -f "$WP_FILE" ]; then
            wp_sz="$(wc -c < "$WP_FILE" 2>/dev/null || echo 0)"
            echo "HAS_WP=1|$wp_sz"
        else
            echo "HAS_WP=0|0"
        fi
        meta_kb="$(df -k /metadata 2>/dev/null | awk 'NR==2 {print $4}')"
        [ -n "$meta_kb" ] && echo "META_FREE_KB=$meta_kb"
        cfg="$(read_theme_cfg)"
        printf 'THEME_CFG=%s\n' "$cfg"
        if [ -d /sdcard/Download ]; then
            ls -1t /sdcard/Download/*.zip /sdcard/Download/*.img 2>/dev/null | head -n 30 | while IFS= read -r f; do
                case "$f" in
                    *.zip) printf 'ZIP=%s\n' "$f" ;;
                esac
                sz="$(wc -c < "$f" 2>/dev/null || echo 0)"
                printf 'REC_CAND=%s|%s\n' "$f" "$sz"
            done
        fi
        ls -1t /sdcard/*.img /sdcard/*.zip 2>/dev/null | head -n 10 | while IFS= read -r f; do
            sz="$(wc -c < "$f" 2>/dev/null || echo 0)"
            printf 'REC_CAND=%s|%s\n' "$f" "$sz"
        done
        if [ -d "$BACKUP_DIR" ]; then
            ls -1t "$BACKUP_DIR"/*.img 2>/dev/null | head -n 10 | while IFS= read -r f; do
                sz="$(wc -c < "$f" 2>/dev/null || echo 0)"
                printf 'BACKUP=%s|%s\n' "$f" "$sz"
            done
        fi
        if [ -d /sdcard/Skyward/themes ]; then
            for d in /sdcard/Skyward/themes/*; do
                [ -f "$d/theme.toml" ] || continue
                tid="$(basename "$d")"
                tname="$(grep -m1 '^name' "$d/theme.toml" | sed 's/.*=[[:space:]]*"\(.*\)".*/\1/')"
                [ -n "$tname" ] || tname="$tid"
                printf 'THEME=%s|%s\n' "$tid" "$tname"
            done
        fi
        ;;
    reboot)
        sync
        case "$ARG" in
            recovery) reboot recovery ;;
            bootloader) reboot bootloader ;;
            fastbootd) reboot fastboot ;;
            brom) reboot brom ;;
            system) reboot ;;
            *) echo "未知重启目标: $ARG" >&2; exit 1 ;;
        esac
        ;;
    bcb)
        rec_state="$(detect_skyward_rec)"
        case "$rec_state" in
            1\|*) ;;
            *)
                echo "未检测到当前槽位安装 Skyward Recovery ($rec_state)，已拒绝写入 BCB 指令" >&2
                exit 1
                ;;
        esac
        case "$ARG" in
            sideload)
                write_bcb "boot-recovery" "$(printf 'recovery\n--sideload\n')"
                reboot recovery
                ;;
            fastboot)
                write_bcb "boot-recovery" "$(printf 'recovery\n--fastboot\n')"
                reboot recovery
                ;;
            update)
                PKG="$3"
                if [ -z "$PKG" ] || [ ! -f "$PKG" ]; then
                    echo "安装包不存在: $PKG" >&2
                    exit 1
                fi
                write_bcb "boot-recovery" "$(printf 'recovery\n--update_package=%s\n' "$PKG")"
                reboot recovery
                ;;
            *)
                echo "未知 BCB 指令: $ARG" >&2
                exit 1
                ;;
        esac
        ;;
    backup_vendor_boot)
        slot="$(getprop ro.boot.slot_suffix)"
        base="recovery"
        part="/dev/block/by-name/${base}${slot}"
        if [ ! -e "$part" ] && [ -e "/dev/block/by-name/vendor_boot${slot}" ]; then
            base="vendor_boot"
            part="/dev/block/by-name/${base}${slot}"
        fi
        if [ ! -e "$part" ]; then
            echo "未找到分区: $part" >&2
            exit 1
        fi
        mkdir -p "$BACKUP_DIR"
        ts="$(date +%Y%m%d-%H%M%S)"
        out="${BACKUP_DIR}/${base}${slot}-${ts}.img"
        dd if="$part" of="$out" bs=1048576 2>/dev/null
        sync
        sum="$(sha256sum "$out" | awk '{print $1}')"
        echo "OK|$out|$sum"
        ;;
    flash_recovery)
        [ -n "$ARG" ] || { echo "请指定要刷入的 Recovery (.img 或 .zip) 路径" >&2; exit 1; }
        flash_zip_or_img "$ARG"
        ;;
    flash_url)
        [ -n "$ARG" ] || { echo "请提供镜像或压缩包下载链接" >&2; exit 1; }
        tmp_dl="/data/local/tmp/skyward_url_pkg"
        rm -f "$tmp_dl"
        fetch_url "$ARG" "$tmp_dl" "$3" >&2
        rc=0
        flash_zip_or_img "$tmp_dl" || rc=$?
        rm -f "$tmp_dl"
        exit $rc
        ;;
    self_patch_rec)
        # Usage: self_patch_rec <kit_zip_or_url|auto> [expected_sha256] [codename_override]
        [ -x "$PACK_BIN" ] || { echo "模块缺少内置打包程序: $PACK_BIN" >&2; exit 1; }
        src="${ARG:-auto}"
        want_sha="$3"
        code_ovr="$4"
        [ "$src" = "auto" ] && [ -z "$want_sha" ] && want_sha="$DEFAULT_KIT_SHA256"
        kit_zip=""
        for cand in /sdcard/Download/skyward-kit.zip /data/local/tmp/skyward-kit.zip; do
            if [ -f "$cand" ] && [ "$(dd if="$cand" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" = "504b0304" ] && unzip -l "$cand" >/dev/null 2>&1; then
                if [ -z "$want_sha" ] || [ "$(sha256sum "$cand" | awk '{print $1}')" = "$want_sha" ]; then
                    kit_zip="$cand"
                    break
                fi
            fi
        done
        if [ -z "$kit_zip" ]; then
            url="$src"
            [ "$url" = "auto" ] && url="$DEFAULT_KIT_URL"
            case "$url" in
                http://*|https://*)
                    kit_zip="/data/local/tmp/skyward-kit.zip"
                    fetch_url "$url" "$kit_zip" "$want_sha" >&2
                    ;;
                *)
                    [ -f "$url" ] || { echo "未找到套件文件: $url" >&2; exit 1; }
                    kit_zip="$url"
                    ;;
            esac
        fi
        kit_dir="/data/local/tmp/skyward_kit"
        rm -rf "$kit_dir"
        mkdir -p "$kit_dir"
        unzip -oq "$kit_zip" -d "$kit_dir"
        cfg_toml="$(find_device_toml "$kit_dir/devices" "$code_ovr")" || {
            rm -rf "$kit_dir"
            echo "当前机型暂无匹配的 devices/*.toml 配置文件，请检查设备代号 (${code_ovr:-$(getprop ro.product.device)})" >&2
            exit 1
        }
        slot="$(getprop ro.boot.slot_suffix 2>/dev/null)"
        base=""
        target=""
        for try_base in recovery vendor_boot; do
            if [ -e "/dev/block/by-name/${try_base}${slot}" ]; then
                base="$try_base"
                target="/dev/block/by-name/${try_base}${slot}"
                break
            fi
        done
        [ -n "$target" ] || { rm -rf "$kit_dir"; echo "未找到可修补的 vendor_boot 或 recovery 分区" >&2; exit 1; }
        mkdir -p "$BACKUP_DIR"
        ts="$(date +%Y%m%d-%H%M%S)"
        bk="${BACKUP_DIR}/pre_${base}${slot}-${ts}.img"
        dd if="$target" of="$bk" bs=1048576 2>/dev/null || { rm -rf "$kit_dir" "$bk"; echo "读取原分区失败: $target" >&2; exit 1; }
        sync
        [ -s "$bk" ] || { rm -rf "$kit_dir" "$bk"; echo "备份原分区为空: $target" >&2; exit 1; }
        out_img="/data/local/tmp/skyward_self_built.img"
        rm -f "$out_img"
        export TMPDIR=/data/local/tmp
        rc=0
        "$PACK_BIN" recovery \
            --stock "$bk" \
            --binary "$kit_dir/skyward" \
            --system-init "$kit_dir/system-init" \
            --config "$cfg_toml" \
            --font "$kit_dir/fonts/MiSansVF.ttf" \
            --mono "$kit_dir/fonts/KirkMono-Regular.ttf" \
            --mono-license "$kit_dir/fonts/KirkMono-OFL.txt" \
            --out "$out_img" >&2 || rc=$?
        last_img="/data/local/tmp/skyward_last_patched.img"
        last_meta="/data/local/tmp/skyward_last_patched.meta"
        if [ "$rc" -eq 0 ]; then
            cp -f "$out_img" "$last_img" && printf '%s\n' "skyward_patched_${base}${slot}-${ts}.img" > "$last_meta"
            write_boot_partition "$out_img" 1 "$bk" || rc=$?
        fi
        rm -rf "$kit_dir" "$out_img"
        if [ "$rc" -eq 0 ] && [ -s "$last_img" ]; then
            echo "PATCHED_READY|$last_img|skyward_patched_${base}${slot}-${ts}.img"
        fi
        exit $rc
        ;;
    save_patched_img)
        last_img="/data/local/tmp/skyward_last_patched.img"
        last_meta="/data/local/tmp/skyward_last_patched.meta"
        [ -s "$last_img" ] || { echo "未找到最近修补生成的镜像，请先执行一次本机修补" >&2; exit 1; }
        fname=""
        [ ! -f "$last_meta" ] || fname="$(head -n1 "$last_meta" | tr -d '\r\n')"
        [ -n "$fname" ] || fname="skyward_patched_$(date +%Y%m%d-%H%M%S).img"
        fname="$(basename "$fname" | tr -cd 'A-Za-z0-9._-')"
        [ -n "$fname" ] || fname="skyward_patched.img"
        user_path="$ARG"
        case "$user_path" in
            "")
                mkdir -p "$PATCHED_DIR"
                dst="$PATCHED_DIR/$fname"
                ;;
            *.img)
                mkdir -p "$(dirname "$user_path")" || { echo "无法创建目标目录: $(dirname "$user_path")" >&2; exit 1; }
                dst="$user_path"
                ;;
            *)
                user_path="${user_path%/}"
                mkdir -p "$user_path" || { echo "无法创建目标目录: $user_path" >&2; exit 1; }
                dst="$user_path/$fname"
                ;;
        esac
        cp -f "$last_img" "$dst" || { echo "保存到内部存储失败: $dst" >&2; exit 1; }
        sync
        real_dst="$dst"
        case "$real_dst" in
            /sdcard/*) real_dst="/storage/emulated/0/${real_dst#/sdcard/}" ;;
        esac
        cmd media_scanner scan "$real_dst" >/dev/null 2>&1 || true
        am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file://$real_dst" >/dev/null 2>&1 || true
        echo "SAVED_PATCHED|$dst"
        ;;
    share_patched_img)
        last_img="/data/local/tmp/skyward_last_patched.img"
        last_meta="/data/local/tmp/skyward_last_patched.meta"
        [ -s "$last_img" ] || { echo "未找到最近修补生成的镜像，请先执行一次本机修补" >&2; exit 1; }
        fname=""
        [ ! -f "$last_meta" ] || fname="$(head -n1 "$last_meta" | tr -d '\r\n')"
        [ -n "$fname" ] || fname="skyward_patched_$(date +%Y%m%d-%H%M%S).img"
        fname="$(basename "$fname" | tr -cd 'A-Za-z0-9._-')"
        mkdir -p "$PATCHED_DIR"
        dst="$PATCHED_DIR/$fname"
        if [ ! -s "$dst" ]; then
            cp -f "$last_img" "$dst" || { echo "写入共享目录失败: $dst" >&2; exit 1; }
            sync
        fi
        real_dst="/storage/emulated/0/Download/SkywardPatched/$fname"
        cmd media_scanner scan "$real_dst" >/dev/null 2>&1 || true
        am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file://$real_dst" >/dev/null 2>&1 || true
        media_id=""
        for _i in 1 2 3; do
            media_id="$(content query --uri content://media/external/file --projection _id --where "_data='$real_dst'" 2>/dev/null | sed -n 's/.*_id=\([0-9][0-9]*\).*/\1/p' | head -n1)"
            [ -n "$media_id" ] && break
            sleep 1
        done
        if [ -n "$media_id" ]; then
            share_uri="content://media/external/file/$media_id"
        else
            share_uri="file://$real_dst"
        fi
        am start --user 0 -a android.intent.action.SEND -t "application/octet-stream" \
            --eu android.intent.extra.STREAM "$share_uri" \
            --es android.intent.extra.SUBJECT "$fname" \
            --es android.intent.extra.TITLE "分享 Skyward 修补镜像" \
            --grant-read-uri-permission >/dev/null 2>&1 || { echo "调起系统分享面板失败" >&2; exit 1; }
        echo "SHARED_PATCHED|$dst|$share_uri"
        ;;
    self_update_module)
        # Usage: self_update_module <zip_url> [expected_sha256]
        url="$ARG"
        want_sha="$3"
        [ -n "$url" ] || { echo "缺少模块更新包下载链接" >&2; exit 1; }
        tmp_zip="/data/local/tmp/skyward-ksu-helper-update.zip"
        rm -f "$tmp_zip"
        fetch_url "$url" "$tmp_zip" "$want_sha" >&2
        if [ "$(dd if="$tmp_zip" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" != "504b0304" ] || ! unzip -l "$tmp_zip" >/dev/null 2>&1; then
            rm -f "$tmp_zip"
            echo "下载的模块包不是有效的 ZIP 文件" >&2
            exit 1
        fi
        new_ver="$(unzip -p "$tmp_zip" module.prop 2>/dev/null | grep -m1 '^version=' | cut -d= -f2- | tr -d '\r\n')"
        [ -n "$new_ver" ] || { rm -f "$tmp_zip"; echo "更新包缺少 module.prop" >&2; exit 1; }
        method=""
        rc=0
        if [ -x /data/adb/ksud ]; then
            method="ksud"
            /data/adb/ksud module install "$tmp_zip" >&2 || rc=$?
        elif command -v ksud >/dev/null 2>&1; then
            method="ksud"
            ksud module install "$tmp_zip" >&2 || rc=$?
        elif [ -x /data/adb/apd ]; then
            method="apd"
            /data/adb/apd module install "$tmp_zip" >&2 || rc=$?
        elif command -v apd >/dev/null 2>&1; then
            method="apd"
            apd module install "$tmp_zip" >&2 || rc=$?
        elif command -v magisk >/dev/null 2>&1; then
            method="magisk"
            magisk --install-module "$tmp_zip" >&2 || rc=$?
        else
            method="inplace"
            stage="/data/local/tmp/skyward_mod_stage"
            rm -rf "$stage"
            mkdir -p "$stage"
            unzip -oq "$tmp_zip" -d "$stage" || rc=$?
            if [ "$rc" -eq 0 ]; then
                rm -rf "$stage/META-INF"
                cp -af "$stage/." "$MOD_DIR/" || rc=$?
                chmod 755 "$MOD_DIR/bin/skyward-helper.sh" "$MOD_DIR/bin/skyward-pack" "$MOD_DIR/service.sh" "$MOD_DIR/action.sh" "$MOD_DIR/customize.sh" 2>/dev/null || true
            fi
            rm -rf "$stage"
        fi
        rm -f "$tmp_zip"
        sync
        if [ "$rc" -ne 0 ]; then
            echo "模块安装失败 (method=$method rc=$rc)" >&2
            exit "$rc"
        fi
        echo "UPDATE_OK|${new_ver}|${method}"
        ;;
    restore_backup)
        [ -n "$ARG" ] || { echo "请指定要恢复的备份 .img 路径" >&2; exit 1; }
        write_boot_partition "$ARG" 0
        ;;
    export_logs)
        mkdir -p "$LOG_DIR"
        ts="$(date +%Y%m%d-%H%M%S)"
        out="${LOG_DIR}/skyward-diag-${ts}.txt"
        {
            echo "=== Skyward Diagnostics ($ts) ==="
            getprop ro.product.model
            getprop ro.boot.slot_suffix
            echo "--- /metadata/skyward/settings.json ---"
            cat "$SFILE" 2>/dev/null || echo "(none)"
            echo "--- dmesg (last 120 lines) ---"
            dmesg 2>/dev/null | tail -n 120 || true
        } > "$out"
        sync
        echo "LOG_OK|$out"
        ;;
    theme_import)
        ZIP="$ARG"
        if [ -z "$ZIP" ] || [ ! -f "$ZIP" ]; then
            echo "主题包不存在: $ZIP" >&2
            exit 1
        fi
        base="$(basename "$ZIP" .zip | tr -c 'A-Za-z0-9_-' '_')"
        dst="/sdcard/Skyward/themes/$base"
        rm -rf "$dst"
        mkdir -p "$dst"
        unzip -oq "$ZIP" -d "$dst"
        if [ ! -f "$dst/theme.toml" ]; then
            sub="$(find "$dst" -maxdepth 2 -name theme.toml | head -n 1)"
            if [ -n "$sub" ]; then
                sdir="$(dirname "$sub")"
                mv "$sdir"/* "$dst"/ 2>/dev/null || true
                rmdir "$sdir" 2>/dev/null || true
            fi
        fi
        if [ ! -f "$dst/theme.toml" ]; then
            rm -rf "$dst"
            echo "无效主题包（未找到 theme.toml）" >&2
            exit 1
        fi
        echo "OK|$base"
        ;;
    theme_apply)
        ID="$ARG"
        [ -n "$ID" ] || { echo "缺少主题 ID" >&2; exit 1; }
        mkdir -p /metadata/skyward
        rm -rf /metadata/skyward/active_theme /metadata/skyward/theme_pending
        if [ "${ID#custom:}" != "$ID" ]; then
            cid="${ID#custom:}"
            sdir="/sdcard/Skyward/themes/$cid"
            [ -f "$sdir/theme.toml" ] || { echo "主题不存在: $sdir" >&2; exit 1; }
            dir_bytes="$(du -sk "$sdir" | awk '{print $1 * 1024}')"
            if [ "$dir_bytes" -gt 25165824 ]; then
                echo "主题包体积过大 (${dir_bytes} 字节，上限 24 MiB)" >&2
                exit 1
            fi
            check_metadata_space "$dir_bytes"
            mkdir -p /metadata/skyward/active_theme
            cp -r "$sdir"/* /metadata/skyward/active_theme/
        fi
        cur="$(read_theme_cfg)"
        IFS='|' read -r _tid lg am dim rad cw _dark <<EOF
$cur
EOF
        dk="true"; [ "$ID" = "light" ] && dk="false"
        write_theme_cfg "$ID" "$lg" "$am" "$dim" "$rad" "$cw" "$dk"
        verified="$(read_theme_cfg)"
        echo "APPLIED|$verified"
        ;;
    theme_config)
        LG="$2"
        AM="$3"
        DIM="$4"
        RAD="$5"
        is_bool01 "$LG" || { echo "参数错误: liquid_glass=$LG" >&2; exit 1; }
        is_bool01 "$AM" || { echo "参数错误: amoled=$AM" >&2; exit 1; }
        awk -v d="$DIM" -v r="$RAD" 'BEGIN {
            if (d !~ /^[0-9]+(\.[0-9]+)?$/ || d < 0 || d > 0.85) exit 1
            if (r !~ /^[0-9]+(\.[0-9]+)?$/ || r < 0 || r > 28) exit 1
        }' || { echo "参数越界: dim=$DIM rad=$RAD" >&2; exit 1; }
        cur="$(read_theme_cfg)"
        IFS='|' read -r tid _lg _am _dim _rad cw dk <<EOF
$cur
EOF
        write_theme_cfg "$tid" "$LG" "$AM" "$DIM" "$RAD" "$cw" "$dk"
        verified="$(read_theme_cfg)"
        echo "CFG_OK|$verified"
        ;;
    set_wallpaper_b64)
        B64_FILE="$ARG"
        [ -f "$B64_FILE" ] || { echo "缺少临时图片文件" >&2; exit 1; }
        mkdir -p /sdcard/Skyward/wallpapers /metadata/skyward
        tmp_wp="/data/local/tmp/skyward_wp_decoded.png"
        base64 -d "$B64_FILE" > "$tmp_wp"
        rm -f "$B64_FILE"
        wp_sz="$(wc -c < "$tmp_wp" 2>/dev/null || echo 0)"
        if [ "$wp_sz" -le 0 ] || [ "$wp_sz" -gt 8388608 ]; then
            rm -f "$tmp_wp"
            echo "壁纸大小超限或为空: ${wp_sz} 字节（允许 1B ~ 8MiB）" >&2
            exit 1
        fi
        # Verify PNG magic header (\x89PNG)
        magic="$(dd if="$tmp_wp" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
        if [ "$magic" != "89504e47" ]; then
            rm -f "$tmp_wp"
            echo "壁纸格式校验失败（非有效 PNG）" >&2
            exit 1
        fi
        check_metadata_space "$wp_sz" || { rm -f "$tmp_wp"; exit 1; }
        mv -f "$tmp_wp" "$WP_FILE"
        chmod 644 "$WP_FILE"
        cp -f "$WP_FILE" /sdcard/Skyward/wallpapers/custom_wallpaper.png
        cur="$(read_theme_cfg)"
        IFS='|' read -r tid _lg am dim rad _cw dk <<EOF
$cur
EOF
        write_theme_cfg "$tid" "1" "$am" "$dim" "$rad" "1" "$dk"
        verified="$(read_theme_cfg)"
        echo "WALLPAPER_OK|${wp_sz}|$verified"
        ;;
    sync_system_theme)
        # Read Android system dark mode
        sys_dk="true"
        night="$(cmd uimode night 2>/dev/null | tr '[:upper:]' '[:lower:]')"
        if echo "$night" | grep -q "no"; then
            sys_dk="false"
        elif echo "$night" | grep -q "yes"; then
            sys_dk="true"
        else
            um="$(settings get secure ui_night_mode 2>/dev/null || true)"
            [ "$um" = "1" ] && sys_dk="false"
        fi
        # Read Monet / system accent hex (#RRGGBB)
        ov="$(settings get secure theme_customization_overlay_packages 2>/dev/null || true)"
        sys_acc="$(printf '%s' "$ov" | awk '
        {
            if (match($0, /"(system_palette|accent_color)"[[:space:]]*:[[:space:]]*"#?([0-9A-Fa-f]{6,8})"/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/.*:[[:space:]]*"#?/, "", s)
                sub(/".*/, "", s)
                if (length(s) == 8) s = substr(s, 3, 6)
                if (length(s) == 6) print "#" toupper(s)
            }
        }')"
        [ -n "$sys_acc" ] || sys_acc="#0D84FF"
        cur="$(read_theme_cfg)"
        IFS='|' read -r _tid lg am dim rad cw _dk <<EOF
$cur
EOF
        new_tid="dark"; [ "$sys_dk" = "false" ] && new_tid="light"
        write_theme_cfg "$new_tid" "$lg" "$am" "$dim" "$rad" "$cw" "$sys_dk"
        # Inject follow_system_theme, system_dark, system_accent into theme block
        awk -v dk="$sys_dk" -v acc="$sys_acc" '
        /"theme_id"[[:space:]]*:/ {
            print
            printf "    \"follow_system_theme\": true,\n"
            printf "    \"system_dark\": %s,\n", dk
            printf "    \"system_accent\": \"%s\",\n", acc
            next
        }
        /"(follow_system_theme|system_dark|system_accent)"[[:space:]]*:/ { next }
        { print }
        ' "$SFILE" > "${SFILE}.tmp" && mv -f "${SFILE}.tmp" "$SFILE" && chmod 600 "$SFILE" && sync
        echo "SYS_THEME_OK|${sys_dk}|${sys_acc}"
        ;;
    clear_wallpaper)
        rm -f "$WP_FILE"
        cur="$(read_theme_cfg)"
        IFS='|' read -r tid lg am dim rad _cw dk <<EOF
$cur
EOF
        write_theme_cfg "$tid" "$lg" "$am" "$dim" "$rad" "0" "$dk"
        verified="$(read_theme_cfg)"
        echo "WALLPAPER_CLEARED|$verified"
        ;;
    theme_install_b64)
        TNAME="$2"
        B64_FILE="$3"
        [ -f "$B64_FILE" ] || { echo "缺少主题包临时文件" >&2; exit 1; }
        safe_name="$(printf '%s' "$TNAME" | tr -c 'A-Za-z0-9_-' '_')"
        [ -n "$safe_name" ] || safe_name="hub_theme"
        tmp_zip="/data/local/tmp/skyward_hub_${safe_name}.zip"
        base64 -d "$B64_FILE" > "$tmp_zip"
        rm -f "$B64_FILE"
        zsz="$(wc -c < "$tmp_zip" 2>/dev/null || echo 0)"
        if [ "$zsz" -le 0 ] || [ "$zsz" -gt 16777216 ]; then
            rm -f "$tmp_zip"
            echo "主题包大小超限: ${zsz} 字节" >&2
            exit 1
        fi
        magic="$(dd if="$tmp_zip" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
        if [ "$magic" != "504b0304" ]; then
            rm -f "$tmp_zip"
            echo "无效 ZIP 文件头" >&2
            exit 1
        fi
        dst="/sdcard/Skyward/themes/$safe_name"
        rm -rf "$dst"
        mkdir -p "$dst"
        unzip -oq "$tmp_zip" -d "$dst"
        rm -f "$tmp_zip"
        if [ ! -f "$dst/theme.toml" ]; then
            rm -rf "$dst"
            echo "主题包缺少 theme.toml" >&2
            exit 1
        fi
        dir_bytes="$(du -sk "$dst" | awk '{print $1 * 1024}')"
        check_metadata_space "$dir_bytes"
        rm -rf /metadata/skyward/active_theme /metadata/skyward/theme_pending
        mkdir -p /metadata/skyward/active_theme
        cp -r "$dst"/* /metadata/skyward/active_theme/
        cur="$(read_theme_cfg)"
        IFS='|' read -r _tid lg am dim rad cw _dk <<EOF
$cur
EOF
        write_theme_cfg "custom:${safe_name}" "$lg" "$am" "$dim" "$rad" "$cw" "true"
        echo "HUB_INSTALLED|custom:${safe_name}"
        ;;
    *)
        echo "用法: $0 {verify_rec|status|reboot|bcb|flash_recovery|flash_url|self_patch_rec|save_patched_img|share_patched_img|restore_backup|backup_vendor_boot|export_logs|theme_import|theme_apply|theme_config|set_wallpaper_b64|clear_wallpaper|sync_system_theme|theme_install_b64}" >&2
        exit 1
        ;;
esac
