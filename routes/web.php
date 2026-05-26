<?php

use App\Http\Controllers\HealthController;
use Illuminate\Support\Facades\Route;

Route::get('/', function () {
    return view('welcome');
});

Route::get('/health',    [HealthController::class, 'health']);
Route::get('/ready',     [HealthController::class, 'ready']);
Route::get('/info',      [HealthController::class, 'info']);
Route::get('/load-test', [HealthController::class, 'loadTest']);
