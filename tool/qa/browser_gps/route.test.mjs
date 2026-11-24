import test from 'node:test';
import assert from 'node:assert/strict';
import { RouteTrack, Journey, coordinate, distance, roadTrack } from './route.mjs';

test('invalid coordinates and unusable road geometry are rejected', () => {
  for (const point of [[91, 0], [0, 181], [NaN, 2], [1], ['2', 1]]) assert.throws(() => coordinate(point));
  assert.throws(() => new RouteTrack([[0, 0], [0, 0]]));
  assert.throws(() => new RouteTrack([[0, 0]]));
});
test('interpolation follows road bends, clamps endpoints and skips duplicate vertices', () => {
  const route = new RouteTrack([[0, 0], [0, 0], [0, .01], [.01, .01]]);
  const quarter = route.at(route.total / 4), threeQuarter = route.at(route.total * .75);
  assert.equal(quarter[0], 0);
  assert.ok(Math.abs(quarter[1] - .005) < 1e-9);
  assert.ok(Math.abs(threeQuarter[0] - .005) < 1e-9);
  assert.ok(Math.abs(threeQuarter[1] - .01) < 1e-9);
  assert.deepEqual(route.at(-50), [0, 0]);
  assert.deepEqual(route.at(route.total + 200), [.01, .01]);
  assert.throws(() => route.at(NaN));
});
test('longitude interpolation crosses the dateline by the short path', () => {
  const route = new RouteTrack([[1, 179.99], [1, -179.99]]);
  assert.ok(route.total < 2300);
  assert.ok(Math.abs(Math.abs(route.at(route.total / 2)[1]) - 180) < 1e-8);
});
test('movement uses metres per second and multiplier rather than route percentages', () => {
  const short = new Journey(new RouteTrack([[0, 0], [0, .01]]));
  const long = new Journey(new RouteTrack([[0, 0], [0, 1]]));
  for (const journey of [short, long]) {
    journey.configure(36, 5); journey.playing = true; journey.advance(2);
    assert.equal(journey.metres, 100);
  }
  assert.notEqual(short.metres / short.track.total, long.metres / long.track.total);
  short.playing = false; short.advance(100); assert.equal(short.metres, 100);
  short.restart(); assert.equal(short.metres, 0); assert.equal(short.playing, false);
});
test('arrival stops at the road endpoint and invalid speed cannot start a journey', () => {
  const journey = new Journey(new RouteTrack([[0, 0], [0, .001]]));
  assert.throws(() => journey.configure(0, 1));
  assert.throws(() => journey.configure(30, 3));
  assert.throws(() => journey.advance(-1));
  journey.playing = true; journey.advance(10000);
  assert.equal(journey.finished, true); assert.equal(journey.playing, false);
  assert.deepEqual(journey.point, [0, .001]);
});
test('road request retains real geometry, validates response and distant road snapping', async () => {
  const reply = coordinates => async () => ({ok:true,json:async()=>({code:'Ok',routes:[{geometry:{type:'LineString',coordinates}}]})});
  const route = await roadTrack([0,0], [0,.01], reply([[0,0],[.005,0],[.01,0]]));
  assert.ok(Math.abs(route.total - distance([0,0],[0,.01])) < 1e-6);
  await assert.rejects(() => roadTrack([0,0],[0,.01], reply([[1,1],[1.01,1]])), /100 m/);
  await assert.rejects(() => roadTrack([0,0],[0,.01], async()=>({ok:false})), /unavailable/);
  await assert.rejects(() => roadTrack([0,0],[0,.01], async()=>({ok:true,json:async()=>({code:'NoRoute'})})), /No driving route/);
});
