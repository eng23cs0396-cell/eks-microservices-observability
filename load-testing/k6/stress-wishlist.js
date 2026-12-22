import http from "k6/http";
import { check, sleep } from "k6";

// Usage: k6 run -e BASE_URL=http://<ALB-DNS> load-testing/k6/stress-wishlist.js
const BASE_URL = __ENV.BASE_URL || "http://localhost:8080";

export const options = {
  stages: [
    { duration: "30s", target: 25 },
    { duration: "2m", target: 100 },
    { duration: "1m", target: 150 },
    { duration: "30s", target: 0 },
  ],
  thresholds: {
    http_req_failed: ["rate<0.05"],
    http_req_duration: ["p(95)<1000"],
  },
};

export default function () {
  const payload = JSON.stringify({
    user_id: `vu-${__VU}`,
    product_id: "OLJCESPC7Z",
    product_name: "Sunglasses",
  });

  const postRes = http.post(`${BASE_URL}/wishlist`, payload, {
    headers: { "Content-Type": "application/json" },
  });
  check(postRes, { "POST /wishlist is 201": (r) => r.status === 201 });

  const listRes = http.get(`${BASE_URL}/wishlist?user_id=vu-${__VU}`);
  check(listRes, { "GET /wishlist is 200": (r) => r.status === 200 });

  if (postRes.status === 201) {
    const createdId = postRes.json("id");
    const delRes = http.del(`${BASE_URL}/wishlist/${createdId}`);
    check(delRes, { "DELETE /wishlist is 200": (r) => r.status === 200 });
  }

  sleep(0.05);
}
