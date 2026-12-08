#!/bin/bash
# CSV(INDEX,IP_ADDR,DESC,RESULT,...)의 IP_ADDR 에 ping 하고 RESULT 열에 OK/FAIL 을 기록한다.
# 사용법: ping_script.sh [csv 파일]
# 종료 코드: 0 모두 OK, 1 FAIL 있음, 2 입력 또는 실행 오류

PARALLEL=32
BOM=$'\xef\xbb\xbf'

die() {
	echo "$*" >&2
	exit 2
}

# 한 줄을 fields 배열로 나눈다. 따옴표를 남기므로 ',' 로 합치면 원문이 된다.
split_csv() {
	# 바이트 단위로 처리해야 UTF-8 로캘에서도 CP949 파일이 해석된다.
	local LC_ALL=C
	local rest=$1
	local re='^([[:blank:]]*"([^"]|"")*"[[:blank:]]*|[[:blank:]]*([^",[:blank:]][^,]*)?)(,(.*))?$'
	fields=()
	while [[ $rest =~ $re ]]; do
		fields+=("${BASH_REMATCH[1]}")
		[[ -n ${BASH_REMATCH[4]} ]] || return 0
		rest=${BASH_REMATCH[5]}
	done
	return 1
}

# 앞뒤의 공백과 따옴표를 뺀 값을 REPLY 에 담는다.
bare() {
	local LC_ALL=C
	local re='^[[:space:]"]*(.*[^[:space:]"])?[[:space:]"]*$'
	[[ $1 =~ $re ]]
	REPLY=${BASH_REMATCH[1]}
}

# lines[$1] 의 4번째 열을 $2 로 바꾼다. 줄 끝의 CR 은 유지한다.
set_result() {
	local line=${lines[$1]} cr=''
	[[ $line == *$'\r' ]] && cr=$'\r' line=${line%$'\r'}
	split_csv "$line"
	fields[2]=${fields[2]-}
	fields[3]=$2
	local IFS=,
	lines[$1]=${fields[*]}$cr
}

ping_host() {
	if [[ $OSTYPE == linux* ]]; then
		ping -c 1 -W 1 "$1" >/dev/null 2>&1
	else
		# Windows ping 은 "대상 호스트에 연결할 수 없음"에도 0 을 반환할 수 있어 응답 내용을 본다.
		# IPv4 응답에는 TTL= 이 있고, IPv6 응답에는 시간 값(=3ms, <1ms)만 있다.
		ping -n 1 -w 1000 "$1" 2>/dev/null | LC_ALL=C grep -qE 'TTL=|[=<][0-9]+ ?ms'
	fi
}

case $OSTYPE in
linux* | msys* | cygwin*) ;;
*) die "지원하지 않는 OS: $OSTYPE" ;;
esac
command -v ping >/dev/null || die "ping 명령을 찾을 수 없습니다."

csv_file=$1
if [[ -z $csv_file ]]; then
	read -r -e -p "csv 파일지정: " csv_file
	# 'my\ hosts.csv' 처럼 이스케이프해서 입력한 경로
	# shellcheck disable=SC2162
	[[ -f $csv_file ]] || read csv_file <<<"$csv_file"
fi
[[ -f $csv_file ]] || die "CSV file doesn't exist: $csv_file"
[[ -r $csv_file && -w $csv_file ]] || die "CSV 파일을 읽고 쓸 수 없습니다: $csv_file"

mapfile -t lines <"$csv_file"

header=${lines[0]-}
header=${header#"$BOM"}
split_csv "${header%$'\r'}" &&
	bare "${fields[0]-}" && [[ $REPLY == INDEX ]] &&
	bare "${fields[1]-}" && [[ $REPLY == IP_ADDR ]] ||
	die "첫 줄이 INDEX,IP_ADDR 로 시작하는 CSV 가 아닙니다: $csv_file"
bare "${fields[3]-}"
case $REPLY in
RESULT) ;;
'' | SKIP) set_result 0 RESULT ;; # SKIP 은 이전 버전이 헤더에 덮어쓴 값
*) die "4번째 열에 결과를 기록하므로 열 이름이 RESULT 여야 합니다: $csv_file" ;;
esac

# ping 을 시작하기 전에 모든 줄을 해석해, 읽을 수 없는 파일은 건드리지 않는다.
targets=()
for ((i = 1; i < ${#lines[@]}; i++)); do
	line=${lines[i]%$'\r'}
	[[ -n $line ]] || continue
	split_csv "$line" || die "$((i + 1))번째 줄을 해석할 수 없습니다: $csv_file"
	bare "${fields[1]-}"
	if [[ -z $REPLY || $REPLY == -* ]]; then
		echo "$((i + 1))번째 줄은 IP 가 없어 건너뜁니다." >&2
		# 이번에 확인하지 않은 행에 이전 결과가 남지 않게 한다.
		[[ -z ${fields[3]-} ]] || set_result "$i" ''
	else
		targets[i]=$REPLY
	fi
done

ok_count=0
fail_count=0
for ((start = 1; start < ${#lines[@]}; start += PARALLEL)); do
	pids=()
	for ((i = start; i < start + PARALLEL; i++)); do
		[[ -n ${targets[i]-} ]] || continue
		ping_host "${targets[i]}" &
		pids[i]=$!
	done
	for i in "${!pids[@]}"; do
		if wait "${pids[i]}"; then
			result=OK color=32
			ok_count=$((ok_count + 1))
		else
			result=FAIL color=31
			fail_count=$((fail_count + 1))
		fi
		set_result "$i" "$result"
		printf 'INDEX: %-5s, IPADDR: %-14s, DESC: %-20s, RESULT: \033[%sm%s\033[0m\n' \
			"${fields[0]}" "${targets[i]}" "${fields[2]}" "$color" "$result"
	done
done

cp -p -- "$csv_file" "$csv_file.bak" || die "백업에 실패해 원본을 변경하지 않았습니다."
# 임시 파일에 모두 쓴 뒤 이름을 바꿔, 기록 도중 실패해도 원본이 잘리지 않게 한다.
# 심볼릭 링크는 가리키는 파일을 바꾸고, cp -p 로 권한을 이어받는다.
target=$(readlink -f -- "$csv_file")
tmp=$target.tmp.$$
cp -p -- "$target" "$tmp" && printf '%s\n' "${lines[@]}" >"$tmp" && mv -f -- "$tmp" "$target" || {
	rm -f -- "$tmp"
	die "기록에 실패해 원본을 변경하지 않았습니다: $csv_file"
}

echo "OK Count: $ok_count"
echo "FAIL Count: $fail_count"
((fail_count == 0)) || exit 1
