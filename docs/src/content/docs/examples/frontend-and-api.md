---
title: A frontend with an API
description: Share one port for an app whose frontend calls a separate API server.
---

Suppose the sandbox runs a Vite frontend on port 5173 and an API on port 8000. If the frontend calls `http://localhost:8000`, it works for the agent but not on your phone, where `localhost` is the phone.

Let Vite pass API requests along, so you share only one port.

## 1. Proxy the API

```js title="vite.config.js" {7-9}
import { defineConfig } from 'vite';

export default defineConfig({
  server: {
    host: '0.0.0.0',
    allowedHosts: ['.ts.net'],
    proxy: {
      '/api': 'http://localhost:8000',
    },
  },
});
```

The API receives the full path, including `/api`.

## 2. Use relative URLs

```js title="In your frontend code" del={1} ins={2}
const res = await fetch('http://localhost:8000/api/items');
const res = await fetch('/api/items');
```

## 3. Share the frontend

```bash
factory share 5173
```

The API can keep listening on localhost, because only Vite talks to it. The browser sees a single address, so you don't need CORS settings either.

## When to share both

Share the API as well if you want to call it directly, for example from a mobile app:

```bash
factory share 5173
factory share 8000
```

The API then has to listen on `0.0.0.0`. If a browser page on the first address calls the second, the API also has to allow that origin with CORS.
