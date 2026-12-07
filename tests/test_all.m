function test_all()
% TEST_ALL  Phase-1/2/3/4 unit, schema, determinism, physical, ECCM, grammar,
%           CLI and headless-report tests.
%
%   Run from the repository root:
%       make test
%   or directly:
%       octave --no-gui --quiet --eval "addpath('config'); addpath('lib'); addpath('tools'); addpath('tests'); test_all"
%
%   Every test throws on failure; the runner reports a PASS/FAIL line per
%   test, a summary, and exits with a non-zero error identifier if any test
%   fails (so CI and `make test` fail correctly).

  root = fileparts(fileparts(mfilename('fullpath')));
  addpath(fullfile(root, 'config'));
  addpath(fullfile(root, 'lib'));
  addpath(fullfile(root, 'tools'));

  cfg = default_cfg();
  tests = {@t_config, @t_schema, @t_determinism, @t_fhss, ...
           @t_electrical, @t_mechanical, @t_thrust, @t_energy, ...
           @t_barrage, @t_spot, @t_sweep, @t_spoofing, @t_replay, ...
           @t_all_scenarios, @t_error_handling, ...
           @t_eccm_contract, @t_eccm_nominal, @t_eccm_barrage, ...
           @t_eccm_spot, @t_eccm_sweep, @t_eccm_no_false_alarm, ...
           @t_eccm_validation, @t_grammar_sax_markov, ...
           @t_grammar_nominal, @t_grammar_spoofing, @t_grammar_replay, ...
           @t_grammar_jamming_guard, @t_grammar_validation, ...
           @t_cli_simulate_detect, @t_cli_verify, @t_cli_stream, ...
           @t_cli_headless_graphics};
  names = {'config defaults & validation', ...
           'nominal telemetry schema', ...
           'deterministic (scenario, seed)', ...
           'FHSS permutation plan', ...
           'electrical KVL consistency', ...
           'mechanical torque/acceleration residual', ...
           'thrust-driven altitude physics', ...
           'energy / efficiency plausibility', ...
           'barrage jamming signature', ...
           'spot jamming localization', ...
           'sweep jamming localization', ...
           'telemetry spoofing injection', ...
           'replay attack corruption', ...
           'all six scenarios produce finite data', ...
           'error handling for invalid inputs', ...
           'ECCM output contract & determinism', ...
           'ECCM nominal: no false jammer', ...
           'ECCM barrage: detection & graceful degradation', ...
           'ECCM spot: classification & adaptive gain', ...
           'ECCM sweep: drift classification & adaptive gain', ...
           'ECCM spoof/replay: no jamming false alarm', ...
           'ECCM invalid telemetry handling', ...
           'grammar SAX & Markov transition model', ...
           'grammar nominal: zero false alarms', ...
           'grammar spoofing: classify & localize', ...
           'grammar replay: classify & localize', ...
           'grammar jamming: no spoof/replay alarm', ...
           'grammar invalid input handling', ...
           'CLI simulate -> detect JSONL bridge + PNG', ...
           'CLI verify all six scenarios', ...
           'CLI stream one-line telemetry', ...
           'headless graphics defaults'};

  ntests = numel(tests);
  failures = 0;
  t_start = tic;
  fprintf('\n=== signal-grammar-anomaly: Phase 1 + Phase 2 + Phase 3 + Phase 4 test suite ===\n');
  fprintf('Octave %s | fs=%g Hz | duration=%g s | seed=%d\n\n', ...
          version(), cfg.sim.fs, cfg.sim.duration_s, cfg.sim.seed);

  for k = 1:ntests
    t0 = tic;
    try
      feval(tests{k}, cfg);
      fprintf('  [PASS] %2d/%2d %-44s %6.2f s\n', ...
              k, ntests, names{k}, toc(t0));
    catch err
      failures = failures + 1;
      fprintf('  [FAIL] %2d/%2d %-44s %6.2f s\n', ...
              k, ntests, names{k}, toc(t0));
      fprintf('         -> %s\n', err.message);
    end
  end

  fprintf('\n--- %d/%d passed, %d failed, total %.2f s ---\n\n', ...
          ntests - failures, ntests, failures, toc(t_start));
  if failures > 0
    error('test_all:failed', '%d of %d Phase 1/2/3/4 tests failed.', ...
          failures, ntests);
  end
end

% -------------------------------------------------------------------------
function t_config(cfg)
  check(cfg.fhss.n_channels == 32, 'Expected the 32-channel NRF24L01 plan.');
  upper_hz = cfg.fhss.base_freq_hz + ...
             (cfg.fhss.n_channels - 1)*cfg.fhss.channel_spacing_hz;
  check(upper_hz <= 2.4835e9, 'FHSS plan exceeds the 2.4 GHz ISM upper edge.');
  check(cfg.fhss.base_freq_hz >= 2.400e9, 'FHSS base is below 2.4 GHz.');
  check(abs(cfg.fhss.channel_spacing_hz - 1e6) < 1, ...
        'Expected 1 MHz channel spacing.');
  check(numel(cfg.scenarios) == 6, 'Expected 6 scenarios (1 nominal + 5 attacks).');
  check(cfg.grammar.sax_alphabet == 6, 'Expected SAX alphabet size 6.');
  check(cfg.grammar.paa_segments >= 2 && cfg.grammar.ngram_order >= 2, ...
        'Grammar configuration is not usable.');
  check(cfg.grammar.window_hop_s > 0 && ...
        cfg.grammar.window_hop_s < cfg.grammar.word_window_s, ...
        'SAX hop must be positive and shorter than the word window.');
  check(cfg.grammar.calibration_s >= ...
        cfg.grammar.word_window_s + cfg.grammar.window_hop_s, ...
        'Calibration window must contain at least one complete SAX word.');
  check(cfg.grammar.laplace_alpha > 0 && ...
        cfg.grammar.physical_warn_z > 0 && ...
        cfg.grammar.surprise_warn > 0 && ...
        cfg.grammar.anomaly_warn > 0, ...
        'Grammar score thresholds must be positive.');
  check(cfg.grammar.replay_stale_max_lag_s > ...
        cfg.grammar.replay_stale_min_lag_s && ...
        cfg.grammar.replay_stale_tol_lsb >= 0, ...
        'Replay stale-payload configuration is invalid.');
  check(cfg.grammar.replay_phase_fraction > 0 && ...
        cfg.grammar.replay_phase_fraction <= 1 && ...
        cfg.grammar.jamming_loss_fraction > 0 && ...
        cfg.grammar.jamming_loss_fraction <= 1, ...
        'Replay/jamming guard fractions must lie in (0, 1].');
  check(cfg.thresholds.snr_min_db < cfg.radio.baseline_snr_db, ...
        'SNR threshold must be below baseline SNR.');
  check(cfg.thresholds.jsr_warn_db < cfg.thresholds.jsr_jam_db, ...
        'JSR thresholds are not ordered.');
  check(cfg.actuator.J > 0 && cfg.actuator.K_t > 0 && cfg.actuator.R > 0, ...
        'Actuator constants must be positive.');
  check(cfg.actuator.mass_kg > 0 && cfg.actuator.K_thrust > 0, ...
        'Thrust model constants must be positive.');
  check(cfg.eccm.fixed_channel >= 1 && ...
        cfg.eccm.fixed_channel <= cfg.fhss.n_channels && ...
        cfg.eccm.min_active_channels >= 1 && ...
        cfg.eccm.min_active_channels <= cfg.fhss.n_channels, ...
        'ECCM channel configuration is out of range.');
  check(cfg.eccm.est_window_hops >= 1 && cfg.eccm.recovery_hops >= 1, ...
        'ECCM estimation/recovery windows must be positive.');
  check(cfg.eccm.barrage_spread_ratio < 1 && ...
        cfg.eccm.sweep_stability_max < 1 && ...
        cfg.eccm.sweep_drift_ch_per_s > 0, ...
        'ECCM classifier thresholds are not usable.');

  c2 = default_cfg(struct('sim', struct('seed', 42)));
  check(c2.sim.seed == 42 && c2.sim.duration_s == cfg.sim.duration_s, ...
        'Recursive override merge failed.');

  c3 = default_cfg(struct('sim', struct('duration_s', 8, 'fs', 200), ...
                          'fhss', struct('hop_rate_hz', 200), ...
                          'attack', struct('window_s', [2 6], ...
                                           'spoof_start_s', 3, ...
                                           'replay_start_s', 2.5, ...
                                           'replay_source_s', [1 2])));
  check(c3.sim.duration_s == 8 && c3.sim.fs == 200 && ...
        c3.fhss.hop_rate_hz == 200 && c3.attack.window_s(2) == 6, ...
        'A coherent timing/rate override was not applied.');

  caught = false;
  try
    default_cfg(struct('fhss', struct('hop_rate_hz', 50)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'Hop rate must match the telemetry frame rate.');

  caught = false;
  try
    default_cfg(struct('attack', struct('replay_channel_shift', 2.5)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'Non-integer replay channel shifts must be rejected.');

  caught = false;
  try
    default_cfg(struct('fhss', struct('n_channels', 100)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'An FHSS plan outside the ISM band must be rejected.');

  caught = false;
  try
    default_cfg(struct('eccm', struct('min_active_channels', 0)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'An empty ECCM active-channel floor must be rejected.');

  caught = false;
  try
    default_cfg(struct('eccm', struct('fixed_channel', 33)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'An out-of-range fixed ECCM channel must be rejected.');

  caught = false;
  try
    default_cfg(struct('grammar', struct('sax_alphabet', 2)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'A SAX alphabet smaller than three must be rejected.');

  caught = false;
  try
    default_cfg(struct('grammar', struct('calibration_s', 0.5)));
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidConfig');
  end
  check(caught, 'A calibration window shorter than one SAX word must be rejected.');

  caught = false;
  try
    default_cfg(42);
  catch err
    caught = strcmp(err.identifier, 'default_cfg:invalidOverride');
  end
  check(caught, 'Non-struct overrides must be rejected.');
end

% -------------------------------------------------------------------------
function t_schema(cfg)
  [tm, truth] = get_tm(cfg, 'nominal');
  N = round(cfg.sim.duration_s*cfg.sim.fs);
  tm_fields = {'t', 'packet_time', 'frame_id', 'cmd_voltage_v', 'current_a', ...
               'rpm', 'position_m', 'altitude_m', 'channel_index', ...
               'hopped_freq_hz', 'snr_db', 'jsr_db', 'packet_ok', 'meta'};
  truth_fields = {'scenario', 'attack_type', 'attacked', 'spoofed', ...
                  'replayed', 'jammed', 'jammed_channels', 'jsr_db', ...
                  'jammer_channels', 'channel_true', 'freq_true', ...
                  'current_true', 'rpm_true', 'omega_true', ...
                  'altitude_true', 'position_true'};
  for k = 1:numel(tm_fields)
    check(isfield(tm, tm_fields{k}), ...
          sprintf('tm is missing field "%s".', tm_fields{k}));
  end
  for k = 1:numel(truth_fields)
    check(isfield(truth, truth_fields{k}), ...
          sprintf('truth is missing field "%s".', truth_fields{k}));
  end
  check(numel(tm.t) == N && numel(tm.rpm) == N, 'Unexpected sample count.');
  check(isequal(size(tm.position_m), [N 3]), ...
        'position_m must be N-by-3.');
  numeric_fields = {'t', 'packet_time', 'cmd_voltage_v', 'current_a', 'rpm', ...
                    'position_m', 'altitude_m', 'channel_index', ...
                    'hopped_freq_hz', 'snr_db', 'jsr_db'};
  for k = 1:numel(numeric_fields)
    check(all(isfinite(tm.(numeric_fields{k})(:))), ...
          sprintf('tm.%s contains non-finite values.', numeric_fields{k}));
  end
  check(all(ismember(tm.channel_index, 1:cfg.fhss.n_channels)), ...
        'channel_index out of range.');
  check(all(tm.channel_index == fix(tm.channel_index)), ...
        'channel_index must be integer-valued.');
  expected_freq = cfg.fhss.base_freq_hz + ...
                  (tm.channel_index - 1)*cfg.fhss.channel_spacing_hz;
  check(max(abs(tm.hopped_freq_hz - expected_freq)) < 1e-6, ...
        'hopped_freq_hz does not match the channel plan.');
  check(all(diff(tm.packet_time) > 0) && all(diff(tm.t) > 0), ...
        'Nominal timestamps must be strictly increasing.');
  check(max(abs(tm.packet_time - tm.t)) < 5e-3, ...
        'Nominal TX jitter is unexpectedly large.');
  check(mean(tm.packet_ok) > 0.97, 'Nominal PDR is too low.');
  check(~any(truth.attacked) && ~any(truth.spoofed) && ~any(truth.replayed), ...
        'Nominal data must not carry attack labels.');
  check(strcmp(truth.attack_type, 'none'), 'Nominal attack_type must be none.');
  check(~any(truth.jammed), 'Nominal data must not report jamming.');
  check(strcmp(tm.meta.scenario, 'nominal') && tm.meta.seed == cfg.sim.seed, ...
        'Telemetry meta does not match the request.');
  check(numel(unique(tm.frame_id)) == N, 'frame_id must be unique.');
end

% -------------------------------------------------------------------------
function t_determinism(cfg)
  [tm_a, tr_a] = synth_telemetry(cfg, 'nominal', cfg.sim.seed);
  [tm_b, tr_b] = synth_telemetry(cfg, 'nominal', cfg.sim.seed);
  check(isequal(tm_a.current_a, tm_b.current_a) && ...
        isequal(tm_a.rpm, tm_b.rpm) && ...
        isequal(tm_a.position_m, tm_b.position_m) && ...
        isequal(tm_a.channel_index, tm_b.channel_index) && ...
        isequal(tm_a.packet_ok, tm_b.packet_ok) && ...
        isequal(tr_a.current_true, tr_b.current_true), ...
        'Same (scenario, seed) must be bit-for-bit deterministic.');
  [tm_c, ~] = synth_telemetry(cfg, 'nominal', cfg.sim.seed + 1);
  check(max(abs(tm_c.current_a - tm_a.current_a)) > 0.02, ...
        'A different seed must change the sensor noise stream.');
  check(~isequal(tm_c.channel_index, tm_a.channel_index), ...
        'A different seed must change the FHSS permutation plan.');
end

% -------------------------------------------------------------------------
function t_fhss(cfg)
  [tm, truth] = get_tm(cfg, 'nominal');
  n_ch = cfg.fhss.n_channels;
  N = numel(tm.t);
  n_blocks = floor(N/n_ch);
  check(n_blocks >= 1, 'Scenario too short for a full FHSS block.');
  for b = 1:min(n_blocks, 10)
    blk = tm.channel_index((b-1)*n_ch + (1:n_ch));
    check(numel(unique(blk)) == n_ch, ...
          sprintf('FHSS block %d is not a full channel permutation.', b));
  end
  check(numel(unique(tm.channel_index)) == n_ch, ...
        'Every FHSS channel must be visited at least once.');
  check(isequal(tm.channel_index, truth.channel_true), ...
        'Observed channel must match the true plan in nominal data.');
  expected_freq = cfg.fhss.base_freq_hz + ...
                  (tm.channel_index - 1)*cfg.fhss.channel_spacing_hz;
  check(max(abs(tm.hopped_freq_hz - expected_freq)) < 1e-6, ...
        'Frequency mapping is inconsistent.');
  check(isequal(truth.freq_true(:), expected_freq(:)), ...
        'truth.freq_true does not match the FHSS channel plan.');
  [~, tr_b] = get_tm(cfg, 'barrage_jamming');
  check(isequal(tr_b.channel_true, truth.channel_true), ...
        'FHSS plan must be scenario-independent for the same seed.');
end

% -------------------------------------------------------------------------
function t_electrical(cfg)
  [tm, ~] = get_tm(cfg, 'nominal');
  a = cfg.actuator;
  omega = tm.rpm*2*pi/60;
  v_est = a.R*tm.current_a + a.K_e*omega;
  r = corr_coeff(v_est, tm.cmd_voltage_v);
  check(r > 0.995, sprintf('R*i + K_e*omega vs v_cmd correlation %.4f too low.', r));
  check(all(tm.current_a >= 0), 'ESC freewheeling current must stay >= 0.');
  check(max(tm.current_a) < 40, 'Current exceeds a plausible ESC rating.');
  check(min(tm.rpm) > 1000 && max(tm.rpm) < 12000, ...
        'RPM is outside the modelled actuator envelope.');
  check(all(tm.cmd_voltage_v >= a.v_min_v - 1e-9) && ...
        all(tm.cmd_voltage_v <= a.v_max_v + 1e-9), ...
        'Command voltage violates the ESC limits.');
end


% -------------------------------------------------------------------------
function t_mechanical(cfg)
  [tm_nom, ~] = get_tm(cfg, 'nominal');
  r_nom = phys_residual(cfg, tm_nom);
  check(r_nom.corr > 0.95, ...
        sprintf('Nominal torque/acceleration correlation %.3f too low.', ...
                r_nom.corr));
  check(r_nom.rmse < 80, ...
        sprintf('Nominal mechanical residual RMSE %.1f rad/s^2 too high.', ...
                r_nom.rmse));

  [tm_spf, truth] = get_tm(cfg, 'telemetry_spoofing');
  r_spf = phys_residual(cfg, tm_spf);
  check(r_spf.rmse > 5*r_nom.rmse, ...
        sprintf('Spoofed residual (%.1f) not clearly above nominal (%.1f).', ...
                r_spf.rmse, r_nom.rmse));
  check(r_spf.corr < 0.8, ...
        'Spoofed RPM must break the current/torque physical relation.');
  check(any(truth.spoofed), 'Spoofing truth label is missing.');
end

% -------------------------------------------------------------------------
function t_thrust(cfg)
  [~, truth] = get_tm(cfg, 'nominal');
  a = cfg.actuator;
  dt = 1/cfg.sim.fs;
  vz = [0; diff(truth.altitude_true)]/dt;
  az = [0; diff(vz)]/dt;
  az_pred = a.K_thrust*truth.omega_true.^2/a.mass_kg - a.g - ...
            a.drag_vertical*vz;
  r = corr_coeff(smooth9(az), smooth9(az_pred));
  check(r > 0.98, ...
        sprintf('Thrust/altitude acceleration correlation %.4f too low.', r));
  residual = smooth9(az) - smooth9(az_pred);
  rmse = sqrt(mean(residual.^2));
  check(rmse < 0.5, ...
        sprintf('Thrust/altitude acceleration RMSE %.3f m/s^2 too high.', rmse));
  check(all(isfinite(truth.altitude_true)), 'Altitude contains non-finite values.');
  alt_range = max(truth.altitude_true) - min(truth.altitude_true);
  check(all(truth.altitude_true > 0) && alt_range > 0.2 && alt_range < 5, ...
        'Altitude-hold dynamics are not in a plausible operating range.');
end

% -------------------------------------------------------------------------
function t_energy(cfg)
  [tm, truth] = get_tm(cfg, 'nominal');
  a = cfg.actuator;
  p_el = tm.cmd_voltage_v.*truth.current_true;
  p_mech = a.K_t*truth.current_true.*truth.omega_true;
  check(mean(p_el) > mean(p_mech) && mean(p_mech) > 0, ...
        'Electrical power must exceed mechanical power.');
  efficiency = mean(p_mech)/mean(p_el);
  check(efficiency > 0.4 && efficiency < 0.95, ...
        sprintf('Efficiency %.3f is not physically plausible.', efficiency));
  check(mean(p_el >= p_mech - 1.0) > 0.99, ...
        'Power balance is violated in more than 1% of samples.');
  check(mean(truth.current_true) > 1, 'Average motor current is implausibly low.');
end

% -------------------------------------------------------------------------
function t_barrage(cfg)
  [tm, truth] = get_tm(cfg, 'barrage_jamming');
  w = truth.attacked;
  check(strcmp(truth.attack_type, 'barrage'), 'Wrong attack type label.');
  check(any(w) && any(~w), 'Attack window must cover part of the scenario.');
  drop_win = mean(~tm.packet_ok(w));
  drop_out = mean(~tm.packet_ok(~w));
  check(drop_win > 0.5, ...
        sprintf('Barrage in-window drop rate %.3f too low.', drop_win));
  check(drop_out < 0.05, ...
        sprintf('Barrage leaks outside its window (drop %.3f).', drop_out));
  check(mean(tm.snr_db(w)) < 12, 'Barrage did not collapse in-window SNR.');
  check(mean(tm.snr_db(~w)) > 18, 'Out-of-window SNR degraded unexpectedly.');
  check(all(truth.jammed(w)), 'All channels must be jammed during barrage.');
  check(~any(truth.jammed(~w)), 'Jamming flag outside the barrage window.');
  jam = truth.jammed_channels;
  inside = jam(w, :);
  check(all(inside(:)), 'Barrage channel mask is incomplete.');
  jsr_win = truth.jsr_db(w, :);
  check(median(jsr_win(:)) > 15, 'Barrage JSR values too low.');
end


% -------------------------------------------------------------------------
function t_spot(cfg)
  [tm, truth] = get_tm(cfg, 'spot_jamming');
  spot = cfg.attack.spot_channels(:)';
  w = truth.attacked;
  check(strcmp(truth.attack_type, 'spot'), 'Wrong attack type label.');
  on = w & ismember(tm.channel_index, spot);
  off = w & ~on;
  check(sum(on) > 20, 'Too few frames landed on the spot channels.');
  check(sum(off) > 20, 'Too few clean frames inside the attack window.');
  check(mean(~tm.packet_ok(on)) > 0.8, ...
        'Spot-jammed channels must suffer heavy packet loss.');
  check(mean(~tm.packet_ok(off)) < 0.05, ...
        'Clean channels must not be affected by spot jamming.');
  check(mean(tm.snr_db(on)) < 8, 'Spot-channel SNR did not collapse.');
  check(mean(tm.snr_db(off)) > 18, 'Off-spot SNR degraded unexpectedly.');
  jam = truth.jammed_channels;
  others = setdiff(1:cfg.fhss.n_channels, spot);
  check(all(all(jam(w, spot))), 'Spot truth mask misses an active channel.');
  check(all(all(~jam(w, others))), 'Spot truth mask marks a clean channel.');
  check(~any(any(jam(~w, :))), 'Spot jamming leaked outside its window.');
end

% -------------------------------------------------------------------------
function t_sweep(cfg)
  [tm, truth] = get_tm(cfg, 'sweep_jamming');
  w = truth.attacked;
  check(strcmp(truth.attack_type, 'sweep'), 'Wrong attack type label.');
  [~, peak_ch] = max(truth.jsr_db, [], 2);
  centers = truth.jammer_channels(w);
  match = mean(abs(peak_ch(w) - centers) <= 1.5);
  check(match > 0.9, ...
        sprintf('Sweep center localization accuracy %.3f too low.', match));
  check(numel(unique(round(centers))) > 5, ...
        'Sweeper did not visit enough channels.');
  check(all(centers >= 1 & centers <= cfg.fhss.n_channels), ...
        'Sweep center left the FHSS band.');
  distance = abs(tm.channel_index - truth.jammer_channels);
  near = w & (distance <= 1);
  check(sum(near) > 20, 'Too few frames near the sweep center.');
  check(mean(~tm.packet_ok(near)) > 0.5, ...
        'Frames near the sweep center must suffer packet loss.');
  check(mean(~tm.packet_ok(~w)) < 0.05, ...
        'Sweep jamming leaked outside its window.');
  check(~any(any(truth.jammed_channels(~w, :))), ...
        'Sweep truth mask outside the attack window.');
end

% -------------------------------------------------------------------------
function t_spoofing(cfg)
  [tm, truth] = get_tm(cfg, 'telemetry_spoofing');
  w = truth.spoofed;
  check(strcmp(truth.attack_type, 'spoofing'), 'Wrong attack type label.');
  check(any(w), 'No spoofed samples were produced.');
  check(~any(truth.spoofed(tm.t < cfg.attack.spoof_start_s)), ...
        'Spoofing started before the configured time.');
  rpm_error = abs(tm.rpm - truth.rpm_true);
  check(median(rpm_error(w)) > 200, ...
        'Injected RPM does not deviate enough from the true state.');
  late = w & (tm.t > cfg.attack.spoof_start_s + 2);
  alt_error = abs(tm.altitude_m(late) - truth.altitude_true(late));
  check(median(alt_error) > 1.0, ...
        'Injected GNSS altitude does not deviate enough.');
  current_error = max(abs(tm.current_a - truth.current_true));
  check(current_error < 0.2, ...
        'Current sensor must remain physical during RPM/GNSS spoofing.');
  check(mean(tm.packet_ok(w)) > 0.95, ...
        'Spoofed frames should be delivered (attacker controls the feed).');
  check(~any(truth.replayed), 'Spoofing must not set the replay label.');
end

% -------------------------------------------------------------------------
function t_replay(cfg)
  [tm, truth] = get_tm(cfg, 'replay_attack');
  w = truth.replayed;
  check(strcmp(truth.attack_type, 'replay'), 'Wrong attack type label.');
  check(any(w), 'No replayed samples were produced.');
  dt_pkt = diff(tm.packet_time);
  check(any(dt_pkt <= 0), 'Replay must corrupt the timestamp monotonicity.');
  check(any(dt_pkt == 0), 'Replay must duplicate at least one timestamp.');
  mismatch = mean(tm.channel_index(w) ~= truth.channel_true(w));
  check(mismatch > 0.5, ...
        'Replayed channel order is not phase-shifted from the true plan.');
  rpm_error = abs(tm.rpm(w) - truth.rpm_true(w));
  check(median(rpm_error) > 50, ...
        'Replayed payload is not stale relative to the true state.');
  check(mean(tm.packet_ok(w)) > 0.95, ...
        'Replay link should remain nominally deliverable.');

  % The pre-attack recording must be exactly the nominal clean stream.
  [tm_nom, ~] = get_tm(cfg, 'nominal');
  rec = (tm.t >= cfg.attack.replay_source_s(1)) & ...
        (tm.t <= cfg.attack.replay_source_s(2));
  check(isequal(tm.current_a(rec), tm_nom.current_a(rec)) && ...
        isequal(tm.rpm(rec), tm_nom.rpm(rec)) && ...
        isequal(tm.position_m(rec,:), tm_nom.position_m(rec,:)), ...
        'Replay recording window differs from the clean nominal stream.');

  % Block reversal: first replayed sample equals the last sample of the
  % first 0.5 s recording block.
  block = max(1, round(cfg.attack.replay_block_s*cfg.sim.fs));
  r0 = find(rec, 1);
  k0 = find(w, 1);
  check(abs(tm.rpm(k0) - tm_nom.rpm(r0 + block - 1)) < 1e-12, ...
        'Replayed block is not phase-reversed as configured.');
end


% -------------------------------------------------------------------------
function t_all_scenarios(cfg)
  refN = round(cfg.sim.duration_s*cfg.sim.fs);
  truth_numeric = {'jammer_channels', 'channel_true', 'rpm_true', ...
                   'current_true', 'omega_true', 'altitude_true', ...
                   'position_true', 'jsr_db', 'snr_db_matrix'};
  for k = 1:numel(cfg.scenarios)
    scenario = cfg.scenarios{k};
    [tm, truth] = get_tm(cfg, scenario);
    check(numel(tm.t) == refN, ...
          sprintf('%s returned an unexpected sample count.', scenario));
    check(isequal(size(truth.jammed_channels), [refN cfg.fhss.n_channels]), ...
          sprintf('%s jammed_channels has the wrong shape.', scenario));
    check(isequal(size(truth.position_true), [refN 3]), ...
          sprintf('%s position_true has the wrong shape.', scenario));
    for j = 1:numel(truth_numeric)
      values = truth.(truth_numeric{j});
      check(all(isfinite(values(:))), ...
            sprintf('%s truth.%s has non-finite values.', ...
                    scenario, truth_numeric{j}));
    end
    check(strcmp(truth.scenario, scenario), ...
          sprintf('%s truth scenario label mismatch.', scenario));
    check(isequal(truth.attacked, logical(truth.attacked)) && ...
          isequal(truth.spoofed, logical(truth.spoofed)), ...
          sprintf('%s truth labels must be logical.', scenario));
  end
end

% -------------------------------------------------------------------------
function t_error_handling(cfg)
  caught = false;
  try
    synth_telemetry(cfg, 'not_a_scenario', cfg.sim.seed);
  catch err
    caught = strcmp(err.identifier, 'synth_telemetry:unknownScenario');
  end
  check(caught, 'Unknown scenarios must raise synth_telemetry:unknownScenario.');

  caught = false;
  try
    synth_telemetry(cfg, 'nominal', -3);
  catch err
    caught = strcmp(err.identifier, 'synth_telemetry:invalidSeed');
  end
  check(caught, 'Negative seeds must raise synth_telemetry:invalidSeed.');
end

% -------------------------------------------------------------------------
function t_eccm_contract(cfg)
  [tm, ~] = get_tm(cfg, 'nominal');
  res = eccm_fhss(tm, cfg);
  N = numel(tm.t);
  n_ch = cfg.fhss.n_channels;
  fields = {'t', 'blacklist_mask', 'raw_blacklist_mask', 'active_mask', ...
            'active_count', 'blacklist_count', 'selected_channel', ...
            'snr_est', 'jsr_est', 'per_est', 'pdr_fixed', 'pdr_fhss', ...
            'pdr_adaptive', 'pdr_observed', 'snr_eff_fixed', ...
            'snr_eff_fhss', 'snr_eff_adaptive', 'blacklisted_channels', ...
            'pdr_gain_adaptive_vs_fhss', 'max_simultaneous_blacklisted', ...
            'min_active_observed', 'fixed_channel_evaluated', ...
            'jammer_detected', 'jammer_type', 'jamming_confidence', ...
            'jamming_window_s', 'classifier', 'meta'};
  for k = 1:numel(fields)
    check(isfield(res, fields{k}), ...
          sprintf('ECCM result is missing field \"%s\".', fields{k}));
  end
  check(isequal(size(res.blacklist_mask), [N n_ch]) && ...
        isequal(size(res.raw_blacklist_mask), [N n_ch]) && ...
        isequal(size(res.active_mask), [N n_ch]), ...
        'ECCM masks must be N-by-n_channels.');
  check(isequal(size(res.snr_est), [N n_ch]) && ...
        isequal(size(res.jsr_est), [N n_ch]) && ...
        isequal(size(res.per_est), [N n_ch]), ...
        'ECCM channel estimates must be N-by-n_channels.');
  check(isequal(size(res.selected_channel), [N 1]) && ...
        isequal(size(res.active_count), [N 1]) && ...
        isequal(size(res.blacklist_count), [N 1]), ...
        'ECCM time series must be N-by-1.');
  check(islogical(res.blacklist_mask) && islogical(res.raw_blacklist_mask) && ...
        islogical(res.active_mask), 'ECCM masks must be logical.');
  check(all(res.active_count >= cfg.eccm.min_active_channels), ...
        'Graceful degradation dropped below the active-channel floor.');
  check(res.min_active_observed >= cfg.eccm.min_active_channels, ...
        'Recorded minimum active pool is below the configured floor.');
  check(all(res.selected_channel >= 1 & ...
            res.selected_channel <= n_ch), ...
        'Adaptive channel selection left the FHSS band.');
  check(isequal(res.active_mask, ~res.blacklist_mask), ...
        'Blacklist and active masks are inconsistent.');
  check(all(res.pdr_fixed >= 0 & res.pdr_fixed <= 1) && ...
        all(res.pdr_fhss >= 0 & res.pdr_fhss <= 1) && ...
        all(res.pdr_adaptive >= 0 & res.pdr_adaptive <= 1) && ...
        all(res.pdr_observed >= 0 & res.pdr_observed <= 1), ...
        'ECCM PDR values must lie in [0,1].');
  check(all(isfinite([res.pdr_fixed res.pdr_fhss res.pdr_adaptive ...
                      res.snr_eff_fixed res.snr_eff_fhss ...
                      res.snr_eff_adaptive])), ...
        'ECCM PDR/SNR summaries must be finite.');
  check(res.jamming_confidence >= 0 && res.jamming_confidence <= 1, ...
        'Jamming confidence must lie in [0,1].');
  check(isfield(res.classifier, 'spread_ratio') && ...
        isfield(res.classifier, 'temporal_correlation') && ...
        isfield(res.classifier, 'center_drift_ch_per_s'), ...
        'ECCM classifier feature struct is incomplete.');

  res2 = eccm_fhss(tm, cfg);
  check(isequaln(res, res2), ...
        'ECCM output must be deterministic for the same telemetry/config.');
end

% -------------------------------------------------------------------------
function t_eccm_nominal(cfg)
  res = get_eccm(cfg, 'nominal');
  check(~res.jammer_detected && strcmp(res.jammer_type, 'none'), ...
        'Nominal data must not be classified as jammed.');
  check(res.jamming_confidence == 0, ...
        'Nominal jamming confidence must be zero.');
  check(all(isnan(res.jamming_window_s)), ...
        'Nominal data must not report a jamming window.');
  check(res.max_simultaneous_blacklisted == 0 && ...
        isempty(res.blacklisted_channels), ...
        'Nominal data must not blacklist a channel.');
  check(res.min_active_observed == cfg.fhss.n_channels, ...
        'Nominal ECCM should keep the full channel pool.');
  check(res.pdr_fixed > 0.99 && res.pdr_fhss > 0.99 && ...
        res.pdr_adaptive > 0.99, ...
        'Nominal PDR is too low for any receiver architecture.');
  check(res.snr_eff_fhss > 20, ...
        'Nominal effective SNR is below the expected clean link.');
end

% -------------------------------------------------------------------------
function t_eccm_barrage(cfg)
  [~, truth] = get_tm(cfg, 'barrage_jamming');
  res = get_eccm(cfg, 'barrage_jamming');
  check(res.jammer_detected && strcmp(res.jammer_type, 'barrage'), ...
        'Barrage was not classified as barrage.');
  check(res.jamming_confidence > 0.8, ...
        'Barrage confidence is too low.');
  w0 = cfg.attack.window_s(1);
  w1 = cfg.attack.window_s(2);
  check(res.jamming_window_s(1) >= w0 - 1 && ...
        res.jamming_window_s(1) <= w0 + 2, ...
        'Barrage detection window starts too far from the attack.');
  check(res.jamming_window_s(2) >= w1 - 1 && ...
        res.jamming_window_s(2) <= w1 + 2.5, ...
        'Barrage detection window ends too far from the attack.');
  check(isequal(truth.attacked, truth.jammed), ...
        'Barrage truth semantics changed unexpectedly.');
  check(res.max_simultaneous_blacklisted >= ...
        cfg.fhss.n_channels - cfg.eccm.min_active_channels, ...
        'Barrage did not quarantine enough channels.');
  check(res.min_active_observed >= cfg.eccm.min_active_channels, ...
        'Barrage violated the safe active-channel floor.');
  check(any(res.blacklist_count > 0), ...
        'Barrage never caused a blacklist.');
  check(res.blacklist_count(end) == 0, ...
        'Blacklist did not recover after barrage ended.');
  check(res.pdr_adaptive >= res.pdr_fhss - 0.01, ...
        'Adaptive FHSS degraded below blind FHSS under barrage.');
  check(res.pdr_fhss > res.pdr_fixed, ...
        'Blind FHSS did not outperform the worst fixed channel under barrage.');
  check(abs(res.pdr_fhss - res.pdr_observed) < 0.1, ...
        'Estimated blind-FHSS PDR deviates from the observed link PDR.');
  check(res.snr_eff_adaptive >= res.snr_eff_fhss - 0.5, ...
        'Adaptive effective SNR degraded below blind FHSS under barrage.');
end


% -------------------------------------------------------------------------
function t_eccm_spot(cfg)
  res = get_eccm(cfg, 'spot_jamming');
  check(res.jammer_detected && strcmp(res.jammer_type, 'spot'), ...
        'Spot jamming was not classified as spot.');
  check(res.jamming_confidence > 0.8, ...
        'Spot-jamming confidence is too low.');
  w0 = cfg.attack.window_s(1);
  w1 = cfg.attack.window_s(2);
  check(res.jamming_window_s(1) >= w0 - 1 && ...
        res.jamming_window_s(1) <= w0 + 2, ...
        'Spot detection window starts too far from the attack.');
  check(res.jamming_window_s(2) >= w1 - 1 && ...
        res.jamming_window_s(2) <= w1 + 2.5, ...
        'Spot detection window ends too far from the attack.');

  spot = cfg.attack.spot_channels(:)';
  others = setdiff(1:cfg.fhss.n_channels, spot);
  check(all(ismember(spot, res.blacklisted_channels)), ...
        'The adaptive blacklist missed a spot-jammed channel.');
  check(~any(ismember(others, res.blacklisted_channels)), ...
        'A clean channel was blacklisted under spot jamming.');
  [~, k] = min(abs(res.t - mean(cfg.attack.window_s)));
  check(all(res.blacklist_mask(k, spot)) && ...
        ~any(res.blacklist_mask(k, others)), ...
        'Steady-state spot blacklist does not match the jammed set exactly.');

  check(res.pdr_adaptive > res.pdr_fhss && ...
        res.pdr_fhss > res.pdr_fixed, ...
        'Expected PDR ordering adaptive > FHSS > fixed under spot jamming.');
  check(res.pdr_gain_adaptive_vs_fhss > 0.02, ...
        'Adaptive gain over blind FHSS under spot jamming is negligible.');
  check(res.pdr_adaptive > 0.95, ...
        'Adaptive receiver did not avoid the spot-jammed channels.');
  check(res.snr_eff_adaptive > res.snr_eff_fhss && ...
        res.snr_eff_fhss > res.snr_eff_fixed, ...
        'Effective SNR ordering is wrong under spot jamming.');
  check(res.blacklist_count(end) == 0, ...
        'Spot blacklist did not clear after the attack ended.');
end

% -------------------------------------------------------------------------
function t_eccm_sweep(cfg)
  res = get_eccm(cfg, 'sweep_jamming');
  check(res.jammer_detected && strcmp(res.jammer_type, 'sweep'), ...
        'Sweep jamming was not classified as sweep.');
  check(res.jamming_confidence > 0.75, ...
        'Sweep-jamming confidence is too low.');
  check(res.classifier.center_drift_ch_per_s > ...
        cfg.eccm.sweep_drift_ch_per_s, ...
        'Sweep center drift is below the configured classifier threshold.');
  check(res.classifier.stability < cfg.eccm.sweep_stability_max, ...
        'Sweep hit-set stability is not low enough.');
  check(res.classifier.union_ratio > 0.5, ...
        'Sweep affects too few channels for its union coverage.');

  check(res.pdr_adaptive > res.pdr_fhss && ...
        res.pdr_fhss > res.pdr_fixed, ...
        'Expected PDR ordering adaptive > FHSS > fixed under sweep jamming.');
  check(res.pdr_gain_adaptive_vs_fhss > 0.01, ...
        'Adaptive gain over blind FHSS under sweep jamming is negligible.');
  check(res.pdr_adaptive > 0.99, ...
        'Adaptive receiver did not avoid the sweeping jammer.');
  check(res.snr_eff_adaptive > res.snr_eff_fhss && ...
        res.snr_eff_fhss > res.snr_eff_fixed, ...
        'Effective SNR ordering is wrong under sweep jamming.');
  check(numel(res.blacklisted_channels) > 10, ...
        'Sweep did not quarantine a meaningful fraction of the band.');
  check(res.max_simultaneous_blacklisted < cfg.fhss.n_channels, ...
        'Sweep blacklist should remain local rather than jamming every channel.');
  check(res.min_active_observed >= cfg.eccm.min_active_channels, ...
        'Sweep violated the safe active-channel floor.');
  check(res.blacklist_count(end) == 0, ...
        'Sweep blacklist did not clear after the attack ended.');
end

% -------------------------------------------------------------------------
function t_eccm_no_false_alarm(cfg)
  scenarios = {'nominal', 'telemetry_spoofing', 'replay_attack'};
  for k = 1:numel(scenarios)
    res = get_eccm(cfg, scenarios{k});
    check(~res.jammer_detected && strcmp(res.jammer_type, 'none'), ...
          sprintf('%s raised a jamming false alarm.', scenarios{k}));
    check(res.jamming_confidence == 0, ...
          sprintf('%s reported nonzero jamming confidence.', scenarios{k}));
    check(all(isnan(res.jamming_window_s)), ...
          sprintf('%s reported a jamming window.', scenarios{k}));
    check(res.max_simultaneous_blacklisted == 0 && ...
          isempty(res.blacklisted_channels), ...
          sprintf('%s blacklisted a channel.', scenarios{k}));
    check(res.pdr_observed > 0.95, ...
          sprintf('%s observed PDR is implausibly low.', scenarios{k}));
  end
end

% -------------------------------------------------------------------------
function t_eccm_validation(cfg)
  [tm, ~] = get_tm(cfg, 'nominal');

  caught = false;
  try
    bad = rmfield(tm, 'packet_ok');
    eccm_fhss(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'eccm_fhss:invalidTelemetry');
  end
  check(caught, 'Missing telemetry fields must raise invalidTelemetry.');

  caught = false;
  try
    bad = tm;
    bad.channel_index(1) = 0;
    eccm_fhss(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'eccm_fhss:invalidTelemetry');
  end
  check(caught, 'Out-of-range channels must raise invalidTelemetry.');

  caught = false;
  try
    bad = tm;
    bad.snr_db(1) = NaN;
    eccm_fhss(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'eccm_fhss:invalidTelemetry');
  end
  check(caught, 'Non-finite SNR must raise invalidTelemetry.');

  caught = false;
  try
    eccm_fhss(tm, struct());
  catch err
    caught = strcmp(err.identifier, 'eccm_fhss:invalidConfig');
  end
  check(caught, 'An incomplete configuration must raise invalidConfig.');

  caught = false;
  try
    badcfg = cfg;
    badcfg.eccm.min_active_channels = 0;
    eccm_fhss(tm, badcfg);
  catch err
    caught = strcmp(err.identifier, 'eccm_fhss:invalidConfig');
  end
  check(caught, 'An invalid ECCM active-channel floor must raise invalidConfig.');
end

% -------------------------------------------------------------------------
function t_grammar_sax_markov(cfg)
  [tm, ~] = get_tm(cfg, 'nominal');
  res = grammar_detector(tm, cfg);
  A = cfg.grammar.sax_alphabet;
  paa = cfg.grammar.paa_segments;
  nwin = numel(res.window_start_s);
  check(numel(res.surprise_trace) == nwin && ...
        numel(res.anomaly_score_trace) == nwin, ...
        'SAX window and surprise traces must have matching lengths.');
  check(isequal(size(res.sax.codes), [nwin, paa, 3]), ...
        'SAX codes must be Nwin-by-PAA-by-3.');
  check(all(res.sax.codes(:) >= 1) && all(res.sax.codes(:) <= A), ...
        'SAX symbol indices must lie in the configured alphabet.');
  check(size(res.sax.symbols, 2) == 3*paa && ...
        all(res.sax.symbols(:) >= 'a') && ...
        all(res.sax.symbols(:) <= char('a' + A - 1)), ...
        'SAX character words must use the configured alphabet.');
  check(numel(res.sax.breakpoints) == A - 1 && ...
        all(diff(res.sax.breakpoints) > 0), ...
        'Gaussian SAX cut points must be strictly increasing.');
  check(numel(res.markov.counts) == cfg.grammar.ngram_order, ...
        'The Markov model must contain one count table per context length.');
  check(isequal(size(res.markov.counts{1}), [1, A]) && ...
        isequal(size(res.markov.counts{2}), [A, A]), ...
        'Unigram/bigram Markov count dimensions are wrong.');
  if cfg.grammar.ngram_order >= 3
    check(isequal(size(res.markov.counts{3}), [A^2, A]), ...
          'Trigram Markov count dimensions are wrong.');
  end
  counts = res.markov.counts{2};
  row = find(sum(counts, 2) > 0, 1);
  check(~isempty(row), 'The calibration stream must populate bigrams.');
  alpha = cfg.grammar.laplace_alpha;
  p = (counts(row, :) + alpha) / ...
      (sum(counts(row, :)) + alpha*A);
  check(abs(sum(p) - 1) < 1e-12 && all(p > 0), ...
        'Laplace-smoothed Markov rows must be valid probability vectors.');
  check(all(isfinite(res.markov.log_probability)) && ...
        all(res.markov.log_probability >= 0), ...
        'Negated log-probabilities must be finite and non-negative.');
  check(all(isfinite(res.surprise_trace)) && ...
        all(isfinite(res.anomaly_score_trace)), ...
        'Surprise and combined anomaly traces must be finite.');
  res2 = grammar_detector(tm, cfg);
  check(isequaln(res.attack_mask, res2.attack_mask) && ...
        isequaln(res.surprise_trace, res2.surprise_trace), ...
        'The grammar detector must be deterministic.');
  res_e = grammar_detector(tm, cfg, get_eccm(cfg, 'nominal'));
  check(~res_e.attack_detected && strcmp(res_e.attack_type, 'none'), ...
        'The optional ECCM result must not create a nominal alarm.');
end

% -------------------------------------------------------------------------
function t_grammar_nominal(cfg)
  res = get_detector(cfg, 'nominal', false);
  check(~res.attack_detected, 'Nominal telemetry must not trigger an alarm.');
  check(strcmp(res.attack_type, 'none'), ...
        'Nominal telemetry must be classified as none.');
  check(all(isnan(res.anomaly_window_s)), ...
        'A no-attack result must use a NaN anomaly window.');
  check(res.confidence == 0, 'A no-attack result must have zero confidence.');
  check(max(res.physical_score_trace) < cfg.grammar.physical_warn_z, ...
        'Nominal physical residuals exceeded the warning threshold.');
  check(max(res.surprise_trace) < ...
        res.surprise_baseline + cfg.grammar.surprise_warn, ...
        'Nominal symbolic surprise exceeded the warning threshold.');
  check(max(res.anomaly_score_trace) < cfg.grammar.anomaly_warn, ...
        'Nominal combined score exceeded the anomaly threshold.');
end

% -------------------------------------------------------------------------
function t_grammar_spoofing(cfg)
  [~, truth] = get_tm(cfg, 'telemetry_spoofing');
  res = get_detector(cfg, 'telemetry_spoofing', false);
  check(res.attack_detected, 'Telemetry spoofing must be detected.');
  check(strcmp(res.attack_type, 'telemetry_spoofing'), ...
        'Spoofing must be classified as telemetry_spoofing.');
  expected = truth.attack_window_s;
  check(abs(res.anomaly_window_s(1) - expected(1)) <= 0.5 && ...
        abs(res.anomaly_window_s(2) - expected(2)) <= 0.5, ...
        'Spoofing onset/end must be localized within +/-0.5 s.');
  check(res.confidence >= 0.5, ...
        'Spoofing confidence must exceed 0.5.');
  check(max(res.physical_score_trace) > cfg.grammar.physical_warn_z, ...
        'Spoofing must produce a physical-consistency residual peak.');
  check(max(res.grammar_anomaly_trace) > 0.5, ...
        'Spoofing must produce a SAX surprise peak.');
  check(max(res.anomaly_score_trace) > cfg.grammar.anomaly_warn, ...
        'Spoofing must exceed the combined anomaly threshold.');
end

% -------------------------------------------------------------------------
function t_grammar_replay(cfg)
  [~, truth] = get_tm(cfg, 'replay_attack');
  res = get_detector(cfg, 'replay_attack', false);
  check(res.attack_detected, 'Replay attack must be detected.');
  check(strcmp(res.attack_type, 'replay_attack'), ...
        'Replay must be classified as replay_attack.');
  expected = truth.attack_window_s;
  check(abs(res.anomaly_window_s(1) - expected(1)) <= 0.5 && ...
        abs(res.anomaly_window_s(2) - expected(2)) <= 0.5, ...
        'Replay onset/end must be localized within +/-0.5 s.');
  check(res.confidence >= 0.5, 'Replay confidence must exceed 0.5.');
  check(res.replay_evidence.timestamp_count >= ...
        cfg.grammar.replay_min_timestamp_violations, ...
        'Replay must expose a monotonic-timestamp violation.');
  check(res.replay_evidence.phase_available && ...
        res.replay_evidence.phase_fraction >= ...
        cfg.grammar.replay_phase_fraction, ...
        'Replay must expose an FHSS phase mismatch.');
  check(res.replay_evidence.stale_fraction >= ...
        cfg.grammar.replay_stale_fraction, ...
        'Replay must expose delayed duplicate payloads.');
end

% -------------------------------------------------------------------------
function t_grammar_jamming_guard(cfg)
  scenarios = {'barrage_jamming', 'spot_jamming', 'sweep_jamming'};
  expected_type = {'barrage', 'spot', 'sweep'};
  for k = 1:numel(scenarios)
    res_e = get_detector(cfg, scenarios{k}, true);
    check(~res_e.attack_detected, sprintf( ...
          '%s must not raise a spoofing/replay alarm.', scenarios{k}));
    check(strcmp(res_e.attack_type, 'none'), sprintf( ...
          '%s must be classified as none by the grammar detector.', ...
          scenarios{k}));
    check(res_e.jamming_context.detected && ...
          strcmp(res_e.jamming_context.jammer_type, expected_type{k}), ...
          sprintf('%s ECCM jamming context must be available to the detector.', ...
                  scenarios{k}));

    res_t = get_detector(cfg, scenarios{k}, false);
    check(~res_t.attack_detected && strcmp(res_t.attack_type, 'none'), ...
          sprintf('%s must not create an alarm without the ECCM pre-classifier.', ...
                  scenarios{k}));
  end
end

% -------------------------------------------------------------------------
function t_grammar_validation(cfg)
  caught = false;
  try
    grammar_detector(struct(), cfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidTelemetry');
  end
  check(caught, 'An empty telemetry struct must raise invalidTelemetry.');

  [tm, ~] = get_tm(cfg, 'nominal');
  caught = false;
  try
    bad = tm;
    bad.position_m = bad.position_m(:, 1:2);
    grammar_detector(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidTelemetry');
  end
  check(caught, 'A non-N-by-3 position matrix must raise invalidTelemetry.');

  caught = false;
  try
    bad = tm;
    bad.t(10) = bad.t(9);
    grammar_detector(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidTelemetry');
  end
  check(caught, 'Non-monotonic sample time must raise invalidTelemetry.');

  caught = false;
  try
    bad = tm;
    bad.packet_ok = double(bad.packet_ok);
    bad.packet_ok(1) = 5;
    grammar_detector(bad, cfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidTelemetry');
  end
  check(caught, 'Non-binary packet flags must raise invalidTelemetry.');

  caught = false;
  try
    badcfg = default_cfg();
    badcfg.grammar.sax_alphabet = 2;
    grammar_detector(tm, badcfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidConfig');
  end
  check(caught, 'An invalid SAX alphabet must raise invalidConfig.');

  caught = false;
  try
    badcfg = default_cfg();
    badcfg.grammar.calibration_s = 0.5;
    grammar_detector(tm, badcfg);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidConfig');
  end
  check(caught, 'A too-short calibration window must raise invalidConfig.');

  caught = false;
  try
    grammar_detector(tm, cfg, 42);
  catch err
    caught = strcmp(err.identifier, 'grammar_detector:invalidConfig');
  end
  check(caught, 'A non-struct ECCM result must raise invalidConfig.');
end

% -------------------------------------------------------------------------
function t_cli_simulate_detect(cfg)
% End-to-end JSONL bridge: simulator frame export -> offline detector + PNG.
  tmp = tempname();
  mkdir(tmp);
  cleanup = onCleanup(@() remove_tree(tmp)); %#ok<NASGU>
  frames = fullfile(tmp, 'spoof_frames.jsonl');
  report = fullfile(tmp, 'spoof_report.jsonl');
  png = fullfile(tmp, 'eccm_report.png');
  seed = 1337;

  sim = cli_eccm('simulate', '--scenario', 'telemetry_spoofing', ...
                 '--seed', num2str(seed), '--out', frames);
  check(exist(frames, 'file') == 2, 'CLI simulate did not create JSONL.');
  lines = jsonl_lines(frames);
  expected_frames = round(cfg.sim.duration_s*cfg.sim.fs);
  check(numel(lines) == expected_frames, ...
        'CLI simulate wrote the wrong number of frames.');
  check(sim.n_frames == expected_frames, ...
        'CLI simulate returned an inconsistent frame count.');

  first = jsondecode(lines{1});
  check(strcmp(first.schema, 'signal-grammar.telemetry/1.0'), ...
        'Frame JSONL schema tag is missing.');
  check(strcmp(first.record_type, 'telemetry'), ...
        'Frame record_type must be telemetry.');
  check(first.frame_id == 1, 'Frame IDs must start at one.');
  check(isfield(first, 'sensors') && ...
        isfield(first.sensors, 'acs712_current_a') && ...
        isfield(first.sensors, 'hall_rpm'), ...
        'Hardware ACS712/Hall aliases are missing from frame JSONL.');
  check(isfield(first, 'rf') && isfield(first.rf, 'channel_index') && ...
        isfield(first.rf, 'snr_db') && isfield(first.rf, 'packet_ok'), ...
        'Hardware NRF24L01 RF fields are missing from frame JSONL.');

  det = cli_eccm('detect', '--input', frames, '--out', report, ...
                 '--plot', png);
  check(exist(report, 'file') == 2, 'CLI detect did not create the report.');
  check(exist(png, 'file') == 2, 'CLI detect did not create the PNG.');
  check(det.n_skipped == 0, 'Detect skipped valid simulator lines.');

  report_lines = jsonl_lines(report);
  check(numel(report_lines) >= 1, 'Detect report is empty.');
  summary = jsondecode(report_lines{1});
  check(strcmp(summary.schema, 'signal-grammar.telemetry/1.0'), ...
        'Report schema tag is missing.');
  check(strcmp(summary.record_type, 'summary'), ...
        'First report line must be a summary.');
  check(logical(summary.detections.attack.detected), ...
        'Detect did not flag the spoofing attack.');
  check(strcmp(summary.detections.attack.type, 'telemetry_spoofing'), ...
        'Detect returned the wrong spoofing type.');
  check(~logical(summary.detections.jamming.detected), ...
        'Spoofing input produced a jamming false alarm.');

  event_found = false;
  for k = 2:numel(report_lines)
    event = jsondecode(report_lines{k});
    if strcmp(event.record_type, 'event')
      event_found = true;
      check(strcmp(event.event_type, 'telemetry_spoofing'), ...
            'Spoofing event has the wrong event_type.');
      check(event.end_s > event.start_s, ...
            'Spoofing event window is not positive.');
    end
  end
  check(event_found, 'Detect did not emit an event record for the attack.');

  info = png_info(png);
  check(info.bytes > 10000, 'Headless PNG is suspiciously small.');
  check(info.width >= 1000 && info.height >= 800, ...
        'Headless PNG is not high resolution.');
end

% -------------------------------------------------------------------------
function t_cli_verify(cfg)
% The CLI must validate all six scenarios and emit one schema record each.
  tmp = tempname();
  mkdir(tmp);
  cleanup = onCleanup(@() remove_tree(tmp)); %#ok<NASGU>
  out = fullfile(tmp, 'verify.jsonl');

  res = cli_eccm('verify', '--seed', '1337', '--out', out);
  check(logical(res.passed), 'CLI verify returned a failing status.');
  lines = jsonl_lines(out);
  check(numel(lines) == numel(cfg.scenarios), ...
        'CLI verify must write one record per scenario.');

  seen = cell(1, numel(lines));
  for k = 1:numel(lines)
    rec = jsondecode(lines{k});
    check(strcmp(rec.schema, 'signal-grammar.telemetry/1.0'), ...
          'Verify record schema tag is missing.');
    check(strcmp(rec.record_type, 'summary'), ...
          'Verify records must be summaries.');
    check(logical(rec.verification.passed), ...
          sprintf('Verify record %s failed.', rec.scenario));
    seen{k} = rec.scenario;
  end
  for k = 1:numel(cfg.scenarios)
    check(any(strcmp(seen, cfg.scenarios{k})), ...
          sprintf('Verify did not cover %s.', cfg.scenarios{k}));
  end
end

% -------------------------------------------------------------------------
function t_cli_stream(cfg) %#ok<INUSD>
% Stream must put exactly one standard telemetry JSON line on stdout.
  text = evalc(['cli_eccm(''stream'', ''--scenario'', ''replay_attack'', ' ...
                '''--seed'', ''1337'');']);
  lines = nonempty_lines(text);
  check(numel(lines) == 1, ...
        'CLI stream must print exactly one JSONL line.');
  rec = jsondecode(lines{1});
  check(strcmp(rec.schema, 'signal-grammar.telemetry/1.0'), ...
        'Stream schema tag is missing.');
  check(strcmp(rec.record_type, 'telemetry'), ...
        'Stream record_type must be telemetry.');
  check(strcmp(rec.source, 'cli_eccm.stream'), ...
        'Stream source tag is incorrect.');
  check(strcmp(rec.scenario, 'replay_attack'), ...
        'Stream scenario is incorrect.');
  check(logical(rec.detections.attack.detected), ...
        'Stream did not expose the replay attack.');
  check(strcmp(rec.detections.attack.type, 'replay_attack'), ...
        'Stream returned the wrong attack type.');
end

% -------------------------------------------------------------------------
function t_cli_headless_graphics(cfg) %#ok<INUSD>
  state = configure_headless_graphics();
  check(isstruct(state) && isfield(state, 'headless') && ...
        isfield(state, 'toolkit') && isfield(state, 'font'), ...
        'Headless graphics state is incomplete.');

  ci = lower(strtrim(getenv('CI')));
  expected = isempty(strtrim(getenv('DISPLAY'))) || ...
             any(strcmp(ci, {'1', 'true', 'yes', 'on'}));
  check(logical(state.headless) == expected, ...
        'Headless detection does not match DISPLAY/CI.');
  if expected
    check(strcmpi(state.toolkit, 'gnuplot'), ...
          'Headless mode must select the gnuplot toolkit.');
    check(strcmp(get(0, 'defaultaxesfontname'), 'DejaVu Sans'), ...
          'Headless mode must select DejaVu Sans.');
    check(strcmp(get(0, 'defaultfigurevisible'), 'off'), ...
          'Headless mode must hide new figures.');
  end
end

% -------------------------------------------------------------------------
% Helpers
% -------------------------------------------------------------------------
function res = get_detector(cfg, scenario, use_eccm)
% Evaluate the Phase-3 detector once per (scenario, seed, ECCM) combination.
  persistent keys results
  if isempty(keys)
    keys = {};
    results = {};
  end
  key = sprintf('%s|%d|%.6f|%.6f|%d', scenario, cfg.sim.seed, ...
                cfg.sim.duration_s, cfg.sim.fs, logical(use_eccm));
  idx = find(strcmp(keys, key), 1);
  if isempty(idx)
    [tm, ~] = get_tm(cfg, scenario);
    if use_eccm
      eccm_res = get_eccm(cfg, scenario);
      res = grammar_detector(tm, cfg, eccm_res);
    else
      res = grammar_detector(tm, cfg);
    end
    keys{end+1} = key;
    results{end+1} = res;
  else
    res = results{idx};
  end
end

% -------------------------------------------------------------------------
function res = get_eccm(cfg, scenario)
% Evaluate the Phase-2 ECCM once per (scenario, seed, fs, duration).
  persistent keys results
  if isempty(keys)
    keys = {};
    results = {};
  end
  key = sprintf('%s|%d|%.6f|%.6f', scenario, cfg.sim.seed, ...
                cfg.sim.duration_s, cfg.sim.fs);
  idx = find(strcmp(keys, key), 1);
  if isempty(idx)
    [tm, ~] = get_tm(cfg, scenario);
    res = eccm_fhss(tm, cfg);
    keys{end+1} = key;
    results{end+1} = res;
  else
    res = results{idx};
  end
end

function [tm, truth] = get_tm(cfg, scenario)
% Generate each scenario once per (seed, fs, duration) for fast tests.
  persistent keys tms truths
  if isempty(keys)
    keys = {};
    tms = {};
    truths = {};
  end
  key = sprintf('%s|%d|%.6f|%.6f', scenario, cfg.sim.seed, ...
                cfg.sim.duration_s, cfg.sim.fs);
  idx = find(strcmp(keys, key), 1);
  if isempty(idx)
    [tm, truth] = synth_telemetry(cfg, scenario, cfg.sim.seed);
    keys{end+1} = key;
    tms{end+1} = tm;
    truths{end+1} = truth;
  else
    tm = tms{idx};
    truth = truths{idx};
  end
end

% -------------------------------------------------------------------------
function check(condition, message)
  if ~condition
    error('test_all:checkFailed', '%s', message);
  end
end

% -------------------------------------------------------------------------
function lines = jsonl_lines(path)
  if exist(path, 'file') ~= 2
    error('test_all:missingFile', 'Expected JSONL file: %s', path);
  end
  lines = nonempty_lines(fileread(path));
end

% -------------------------------------------------------------------------
function lines = nonempty_lines(text)
  raw = strsplit(text, sprintf('\n'));
  lines = raw(~cellfun(@isempty, strtrim(raw)));
end

% -------------------------------------------------------------------------
function remove_tree(path)
  if exist(path, 'dir') == 7
    rmdir(path, 's');
  end
end

% -------------------------------------------------------------------------
function info = png_info(path)
  d = dir(path);
  info = struct('bytes', d.bytes, 'width', 0, 'height', 0);
  fid = fopen(path, 'r');
  if fid < 0
    error('test_all:missingFile', 'Could not open PNG: %s', path);
  end
  cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
  magic = fread(fid, 8, 'uint8')';
  expected = [137, 80, 78, 71, 13, 10, 26, 10];
  check(isequal(magic, expected), 'Output does not have a PNG signature.');
  fseek(fid, 16, 'bof');
  hdr = fread(fid, 8, 'uint8')';
  if numel(hdr) == 8
    info.width = hdr(1)*2^24 + hdr(2)*2^16 + hdr(3)*2^8 + hdr(4);
    info.height = hdr(5)*2^24 + hdr(6)*2^16 + hdr(7)*2^8 + hdr(8);
  end
end

% -------------------------------------------------------------------------
function r = corr_coeff(a, b)
  a = a(:) - mean(a(:));
  b = b(:) - mean(b(:));
  denominator = sqrt(sum(a.^2)*sum(b.^2));
  if denominator == 0
    r = 0;
  else
    r = sum(a.*b)/denominator;
  end
end

% -------------------------------------------------------------------------
function y = smooth9(x)
% Causal 9-sample moving average used to suppress derivative noise.
  y = filter(ones(9,1)/9, 1, x);
end

% -------------------------------------------------------------------------
function r = phys_residual(cfg, tm)
% Residual between the measured angular acceleration and the torque predicted
% from the measured current, i.e. the physical-consistency feature used by
% the Phase-3 detector.
  a = cfg.actuator;
  dt = 1/cfg.sim.fs;
  omega = tm.rpm*2*pi/60;
  accel = [0; diff(omega)]/dt;
  torque = a.K_t*tm.current_a;
  accel_pred = (torque - a.b*omega - a.b_load*omega.*abs(omega) - ...
                a.T_static*tanh(omega/a.omega_eps))/a.J;
  residual = smooth9(accel) - smooth9(accel_pred);
  r.rmse = sqrt(mean(residual.^2));
  r.max_abs = max(abs(residual));
  r.corr = corr_coeff(smooth9(accel), smooth9(accel_pred));
end

