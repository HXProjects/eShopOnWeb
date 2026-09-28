import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.API_URL;

export const options = {
  // Hold long enough for the 5-min avg CPU > 70% autoscale rule on plan 2 to fire
  stages: [
    { duration: '2m', target: 300 },
    { duration: '15m', target: 300 },
    { duration: '2m', target: 0 },
  ],
  thresholds: {
    http_req_failed: ['rate<0.05'],
    http_req_duration: ['p(95)<2000'],
  },
};

export default function () {
  const endpoints = [
    `${BASE_URL}/api/catalog-items`,
    `${BASE_URL}/api/catalog-brands`,
    `${BASE_URL}/api/catalog-types`,
  ];

  const url = endpoints[Math.floor(Math.random() * endpoints.length)];
  const response = http.get(url);

  check(response, {
    'status is 200': (r) => r.status === 200,
    'response time < 2s': (r) => r.timings.duration < 2000,
  });

  sleep(0.1);
}
