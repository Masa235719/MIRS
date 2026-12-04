"""ロボット側 ROS2 ノード: 画像トピックを購読 → 評価サーバーへ POST → /stress/* を publish。
評価は重いのでサーバー任せ（peroson_detect / モデルは import しない）。

起動: make robot [STRESS_URL=http://<サーバーIP>:8000/ ← 省略=同一LANで自動探索(UDP 8001)] [IMAGE_TOPIC=/image_raw] [STRESS_TOKEN=secret]
parameters: url, image_topic, max_fps(既定10) と alert_* （stress_alert_node と同じ）
"""

import threading
import time

import rclpy
from cv_bridge import CvBridge
from rclpy.node import Node
from rclpy.qos import DurabilityPolicy, QoSProfile, ReliabilityPolicy
from sensor_msgs.msg import Image
from std_msgs.msg import Bool, Float32, Int32MultiArray

import config
from stress_alert import SustainedAlert
from stress_client import discover, evaluate


class StressRobotNode(Node):
    def __init__(self):
        super().__init__("stress_robot_node")
        for k, v in (("url", "auto"), ("image_topic", "/image_raw"), ("max_fps", 10.0),
                     ("alert_threshold", float(config.ALERT_THRESHOLD)),
                     ("alert_hold_sec", float(config.ALERT_HOLD_SEC)),
                     ("alert_stale_sec", float(config.ALERT_STALE_SEC)),
                     ("alert_mode", config.ALERT_MODE)):
            self.declare_parameter(k, v)
        p = lambda k: self.get_parameter(k).value
        self.url, self.min_dt = (None if p("url") == "auto" else p("url")), 1.0 / p("max_fps")
        self.auto = self.url is None  # auto: サーバーのビーコンを探す。切れたら探し直す
        self.detector = SustainedAlert(p("alert_threshold"), p("alert_hold_sec"),
                                       p("alert_stale_sec"), p("alert_mode"))
        latched = QoSProfile(depth=1, reliability=ReliabilityPolicy.RELIABLE,
                             durability=DurabilityPolicy.TRANSIENT_LOCAL)
        self.pub_alert = self.create_publisher(Bool, "/stress/alert", latched)
        self.pub_ids = self.create_publisher(Int32MultiArray, "/stress/alert_ids", latched)
        self.pub_max = self.create_publisher(Float32, "/stress/max", 10)
        self.pub_mean = self.create_publisher(Float32, "/stress/mean", 10)
        self._alert = None
        self._publish_alert(False, [])
        self.bridge = CvBridge()
        self._frame = None            # (frame, ts) 最新1枚だけ保持＝送信が遅れても溜めない
        self._cv = threading.Condition()
        self.create_subscription(Image, p("image_topic"), self.on_image, 1)
        self.create_timer(0.2, self.tick)
        threading.Thread(target=self.sender, daemon=True).start()
        self.get_logger().info(f"{p('image_topic')} -> {self.url or 'auto(探索中)'}")

    def _publish_alert(self, alert, ids):
        self._alert = alert
        self.pub_alert.publish(Bool(data=alert))
        self.pub_ids.publish(Int32MultiArray(data=[i for i in ids if i is not None]))

    def on_image(self, msg):
        ts = msg.header.stamp.sec + msg.header.stamp.nanosec * 1e-9
        with self._cv:
            self._frame = (self.bridge.imgmsg_to_cv2(msg, "bgr8"), ts)
            self._cv.notify()

    def sender(self):
        last = 0.0
        while rclpy.ok():
            with self._cv:
                self._cv.wait_for(lambda: self._frame is not None, timeout=1.0)
                item, self._frame = self._frame, None
            if self.url is None:  # 探索中は画像を捨てて待つ（discover が最大2秒ブロック）
                self.url = discover()
                if self.url:
                    self.get_logger().info(f"server found: {self.url}")
                continue
            if item is None or time.time() - last < self.min_dt:
                continue
            last = time.time()
            try:
                r = evaluate(item[0], self.url, item[1])
            except Exception as e:  # サーバー断でもノードは生かす
                self.get_logger().warn(f"server error: {e}", throttle_duration_sec=5.0)
                if self.auto:
                    self.url = None  # サーバーのIP/再起動に追従
                continue
            if r.get("score") is not None:
                self.detector.update(time.time(), r.get("face_id"), r["score"])

    def tick(self):
        r = self.detector.evaluate(time.time())
        self.pub_max.publish(Float32(data=float(r["max"])))
        self.pub_mean.publish(Float32(data=float(r["mean"])))
        if r["alert"] != self._alert:
            self._publish_alert(r["alert"], r["ids"])
            self.get_logger().warn(f"stress alert={r['alert']} ids={r['ids']}")


def main():
    rclpy.init()
    node = StressRobotNode()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.destroy_node()
        if rclpy.ok():
            rclpy.shutdown()


if __name__ == "__main__":
    main()
