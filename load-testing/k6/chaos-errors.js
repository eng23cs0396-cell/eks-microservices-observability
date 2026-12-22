import http from "k6/http";
import { check, sleep } from "k6";

// Usage: k6 run -e BASE_URL=http://<ALB-DNS> load-testing/k6/chaos-errors.js
const BASE_URL = __ENV.BASE_URL || "http://localhost:8080";

export const options = {
  vus: 5,
  duration: "90s",
};

export default function () {
  const res = http.get(`${BASE_URL}/wishlist/chaos/error`);
  check(res, { "chaos endpoint returned 500": (r) => r.status === 500 });
  sleep(0.5);
}
