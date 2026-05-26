<?php

namespace App\Http\Controllers;

use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Throwable;

class HealthController extends Controller
{
    public function health(): JsonResponse
    {
        return response()->json(['status' => 'ok']);
    }

    public function ready(): JsonResponse
    {
        $checks = [];
        $ok = true;

        try {
            DB::connection()->getPdo();
            $checks['database'] = 'ok';
        } catch (Throwable $e) {
            $ok = false;
            $checks['database'] = 'unavailable';
        }

        return response()->json(
            [
                'status' => $ok ? 'ready' : 'not_ready',
                'checks' => $checks,
            ],
            $ok ? 200 : 503,
        );
    }

    public function info(): JsonResponse
    {
        return response()->json([
            'pod'       => gethostname() ?: 'unknown',
            'timestamp' => now()->toIso8601String(),
            'memory'    => [
                'usage_bytes'      => memory_get_usage(true),
                'peak_bytes'       => memory_get_peak_usage(true),
                'usage_human'      => $this->humanBytes(memory_get_usage(true)),
                'peak_human'       => $this->humanBytes(memory_get_peak_usage(true)),
                'limit'            => ini_get('memory_limit'),
            ],
            'php'       => PHP_VERSION,
            'laravel'   => app()->version(),
        ]);
    }

    public function loadTest(Request $request): JsonResponse
    {
        $duration = (float) $request->query('duration', 5);
        $iterations = (int) $request->query('iteration', 1_000_000);

        $duration = max(0.0, min($duration, 60.0));
        $iterations = max(1, min($iterations, 100_000_000));

        $start = microtime(true);
        $deadline = $start + $duration;
        $done = 0;

        while (microtime(true) < $deadline) {
            for ($i = 0; $i < $iterations; $i++) {
                sqrt(mt_rand());
                $done++;
                if (microtime(true) >= $deadline) {
                    break;
                }
            }
        }

        $elapsed = microtime(true) - $start;

        return response()->json([
            'pod'              => gethostname() ?: 'unknown',
            'duration_seconds' => round($elapsed, 4),
            'iterations_done'  => $done,
            'iterations_per_s' => $elapsed > 0 ? (int) round($done / $elapsed) : $done,
        ]);
    }

    private function humanBytes(int $bytes): string
    {
        $units = ['B', 'KB', 'MB', 'GB'];
        $i = 0;
        $val = $bytes;
        while ($val >= 1024 && $i < count($units) - 1) {
            $val /= 1024;
            $i++;
        }
        return sprintf('%.2f %s', $val, $units[$i]);
    }
}
