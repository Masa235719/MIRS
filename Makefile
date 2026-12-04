# 定点観測ストレス評価スクリプトの開発用ショートカット
# 使い方: make run / make serve / make ros2 / make clean / make clean-profiles / make clean-all / make show-profiles
#         make bootstrap / make deploy / make freeze / make paths   (本番=Raspberry Pi 用)
# ※ Windows で make が無い場合は run.ps1 を使う: .\run.ps1 <target>
#
# 出力ファイルは MIRS_DATA_DIR（既定はリポジトリ外のユーザーデータ領域）に出る。
# 場所を確認したいときは make paths。

PYTHON ?= python

.PHONY: run clean clean-profiles clean-all show-profiles help \
        bootstrap deploy freeze paths migrate prefetch serve ros2 robot robot-check

help:
	@echo "[dev]  (Windows: .\\run.ps1 <target>)"
	@echo "  run            通常起動（カメラ映像＋HUD）"
	@echo "  serve          評価サーバー起動 http://localhost:8000/ (PORT, STRESS_TOKEN)"
	@echo "  ros2           ROS2ノード起動 (ROS_MODE=both で映像表示あり)"
	@echo "  robot          ロボット側ノード: 画像をサーバーへ投げる (STRESS_URL, IMAGE_TOPIC, STRESS_TOKEN)"
	@echo "  robot-check    サーバー疎通確認 (STRESS_URL)"
	@echo "  paths          出力先・モデル置き場を表示"
	@echo "  show-profiles  保存済みプロファイルを表示"
	@echo "  clean          セッション出力（CSV・グラフ）を削除"
	@echo "  clean-profiles 学習した平常状態・人物IDを削除"
	@echo "  clean-all      clean + clean-profiles"
	@echo "[prod] (make のみ / Raspberry Pi)"
	@echo "  bootstrap      初回セットアップ（venv・データ領域・モデル取得）"
	@echo "  deploy         GitHub の最新版へ更新"
	@echo "  freeze         依存バージョンを requirements.lock.txt に固定"
	@echo "  migrate        旧配置の生成物・モデルを DATA_DIR へ移行"
	@echo "  prefetch       モデルを事前ダウンロード"
	@echo "詳細: COMMANDS.md"

run:
	$(PYTHON) peroson_detect.py

# 評価サーバー起動（PORT / STRESS_TOKEN は環境変数）。ブラウザで http://localhost:8000/ を開くと
# Webカメラを疑似ロボットとして送れるテストページが出る（実ロボット不要の検証用）。
serve:
	$(PYTHON) stress_server.py

# ROS2ノードとして起動（要 source /opt/ros/jazzy/setup.bash）。映像表示ありは ROS_MODE=both
ROS_MODE ?= ros2
ros2:
	$(PYTHON) peroson_detect.py --output-mode $(ROS_MODE)

# ロボット側: 画像トピックをサーバーへ投げて /stress/* を publish（要 source /opt/ros/jazzy/setup.bash）
# 例: make robot STRESS_URL=http://100.x.y.z:8000/ STRESS_TOKEN=secret IMAGE_TOPIC=/camera/image_raw
STRESS_URL ?= auto
IMAGE_TOPIC ?= /image_raw
robot:
	$(PYTHON) stress_robot_node.py --ros-args -p url:=$(STRESS_URL) -p image_topic:=$(IMAGE_TOPIC)

# サーバー疎通確認（Webカメラ1枚ずつ送って score を表示。Ctrl+C で終了）
robot-check:
	$(PYTHON) stress_client.py $(STRESS_URL)

# 出力先・モデル置き場を表示（リポジトリ外にあることの確認用）
paths:
	$(PYTHON) -c "import config;print('DATA_DIR :',config.DATA_DIR);print('MODEL_DIR:',config.MODEL_DIR);print('REPO_DIR :',config.REPO_DIR)"

# セッション出力（ログ・グラフ・キャッシュ）だけ消す
# 削除は rm 非依存にするため python 経由（Windowsのmake環境でも動くように）
clean:
	-$(PYTHON) -c "import os,shutil,config;[os.remove(p) for p in (config.STRESS_CSV_PATH,config.STRESS_GRAPH_PATH) if os.path.exists(p)];shutil.rmtree(os.path.join(config.REPO_DIR,'__pycache__'),ignore_errors=True)"

# 学習した平常状態・人物ID（定点観測データ）を消す＝開発中のリセット
clean-profiles:
	-$(PYTHON) -c "import os,config;[os.remove(p) for p in (config.PROFILES_JSON_PATH,config.SESSION_HISTORY_PATH) if os.path.exists(p)]"

# すべて消す
clean-all: clean clean-profiles

# 保存済みプロファイルを整形表示
show-profiles:
	$(PYTHON) -c "import json,config;print(json.dumps(json.load(open(config.PROFILES_JSON_PATH,encoding='utf-8')),indent=2,ensure_ascii=False))"

# ---- 本番(Raspberry Pi)用 ----------------------------------------------------

# 初回セットアップ（venv・データ領域をリポジトリ外に作り、モデルを先に取得）
bootstrap:
	bash scripts/bootstrap.sh

# バージョン更新（GitHub に完全一致させる。requirements に変更が無ければ pip はスキップ）
deploy:
	bash scripts/deploy.sh

# 現在の環境の厳密なバージョンを lock ファイルへ固める（これを commit する）
freeze:
	$(PYTHON) -m pip freeze --exclude-editable > requirements.lock.txt
	@echo "requirements.lock.txt を更新した。git add して commit してください。"

# 旧配置（リポジトリ内）に残った生成物・モデルを DATA_DIR へ引っ越す
migrate:
	$(PYTHON) scripts/migrate_local_data.py

# モデルを事前ダウンロード（既にあれば何もしない）
prefetch:
	$(PYTHON) scripts/prefetch_models.py
