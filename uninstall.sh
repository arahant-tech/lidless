#!/bin/bash
# Lidless 완전 제거: 앱 종료 → 잠자기 설정 원복 → sudoers 규칙 삭제 → 앱 삭제
set -u

pkill -TERM -x Lidless 2>/dev/null && sleep 0.5
sudo /usr/bin/pmset -a disablesleep 0
sudo /bin/rm -f /etc/sudoers.d/lidless
/usr/bin/tccutil reset Accessibility com.ryu.lidless >/dev/null 2>&1 || true
rm -rf /Applications/Lidless.app
defaults delete com.ryu.lidless 2>/dev/null || true

echo "✓ Lidless 를 제거했습니다. (로그인 항목은 시스템 설정 > 일반 > 로그인 항목에서 정리됩니다)"
