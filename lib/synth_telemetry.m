function [tm, truth] = synth_telemetry(cfg, scenario, seed)
% SYNTH_TELEMETRY  Physically consistent actuator/FHSS telemetry + attacks.
%
%   [TM, TRUTH] = SYNTH_TELEMETRY(CFG, SCENARIO, SEED) generates one Phase-1
%   scenario. The plant is a continuous-time electromechanical model (winding
%   current, rotor speed, propeller load, vertical thrust dynamics) solved with
%   an exact zero-order-hold current update and a trapezoidal torque balance.
%   ACS712 current, Hall-effect RPM and GNSS position sensors are derived from
%   the same physical state. Radio frames carry an FHSS channel, SNR/JSR and a
%   logistic packet-error-model delivery flag.
%
%   SCENARIO is one of CFG.SCENARIOS:
%     'nominal'            clean FHSS + physically consistent sensors
%     'barrage_jamming'    broadband SNR collapse + packet loss
%     'spot_jamming'       high-power narrowband jammer on fixed channels
%     'sweep_jamming'      jammer sweeping across the FHSS band
%     'telemetry_spoofing' fake RPM/GNSS injected, current left physical
%     'replay_attack'      stale telemetry replayed with corrupted timestamp
%                          and channel phase order
%
%   TM (telemetry frame, N-by-1 columns unless noted):
%     t, packet_time, frame_id, cmd_voltage_v, current_a, rpm,
%     position_m (N-by-3), altitude_m, channel_index, hopped_freq_hz,
%     snr_db, jsr_db, packet_ok (logical), meta (struct)
%
%   TRUTH (ground truth for scoring / detector development):
%     scenario, attack_type, attacked, spoofed, replayed, jammed,
%     jammed_channels, jsr_db, snr_db_matrix, jammer_channels, spot_channels,
%     channel_true, freq_true, channel_observed, snr_no_jam_db,
%     current_true, rpm_true,
%     omega_true, omega_dot_true, altitude_true, position_true,
%     cmd_voltage_true, packet_time_clean, attack_window_s, notes, ...
%
%   The output is fully deterministic for a given (SCENARIO, SEED).
%   See also DEFAULT_CFG, TEST_ALL.

  if (nargin < 1) || isempty(cfg)
    cfg = default_cfg();
  end
  if (nargin < 2) || isempty(scenario)
    scenario = 'nominal';
  end
  if (nargin < 3) || isempty(seed)
    seed = cfg.sim.seed;
  end

  scenario = lower(strtrim(char(scenario)));
  seed = double(seed);
  if ~any(strcmp(scenario, cfg.scenarios))
    error('synth_telemetry:unknownScenario', ...
          'Unknown scenario "%s". Valid scenarios: %s', ...
          scenario, strjoin(cfg.scenarios, ', '));
  end
  if ~isscalar(seed) || ~isfinite(seed) || seed < 0 || seed ~= fix(seed)
    error('synth_telemetry:invalidSeed', ...
          'SEED must be a non-negative integer.');
  end

  % Deterministic random streams (channel plan, noise, packet draws).
  rand('state', seed);
  randn('state', seed);

  fs = cfg.sim.fs;
  dt = 1/fs; %#ok<NASGU>
  N = max(1, round(cfg.sim.duration_s*fs));
  t = (0:N-1)'/fs;
  n_ch = cfg.fhss.n_channels;

  % --- FHSS plan and RF channel quality --------------------------------
  [channel_true, freq_true] = fhss_sequence(cfg, N);
  snr_clean = baseline_snr(cfg, t, N);
  jsr_db = ambient_jsr(cfg, t, N, n_ch);
  idx_window = (t >= cfg.attack.window_s(1)) & (t < cfg.attack.window_s(2));
  [jsr_db, jammed_channels, jammer_center, attack_type] = ...
      apply_jammer(cfg, scenario, t, jsr_db, idx_window, n_ch);
  jsr_db = min(max(jsr_db, -30), 40);
  snr_db = bsxfun(@minus, snr_clean, 10*log10(1 + 10.^(jsr_db/10)));
  snr_db = snr_db + cfg.radio.snr_jitter_db*randn(N, n_ch);

  % --- Electromechanical plant and sensor suite ------------------------
  plant = simulate_plant(cfg, t);
  [current_meas, rpm_meas, pos_meas] = sensor_model(cfg, plant, t, N);

  % --- Timestamps and observed channel (attacks may corrupt both) ------
  packet_time = t + cfg.radio.tx_jitter_std_s*randn(N,1);
  channel = channel_true;
  packet_time_clean = packet_time;

  attacked = false(N,1);
  spoofed = false(N,1);
  replayed = false(N,1);
  attack_start_s = NaN;
  attack_end_s = NaN;
  if any(strcmp(attack_type, {'barrage', 'spot', 'sweep'}))
    attacked = idx_window;
    attack_start_s = cfg.attack.window_s(1);
    attack_end_s = cfg.attack.window_s(2);
  end

  % --- Attack payload injection ---------------------------------------
  if strcmp(scenario, 'telemetry_spoofing')
    attack_type = 'spoofing';
    active = (t >= cfg.attack.spoof_start_s);
    attacked = active;
    spoofed = active;
    attack_start_s = cfg.attack.spoof_start_s;
    attack_end_s = cfg.sim.duration_s;
    [rpm_meas, pos_meas] = inject_spoof(cfg, t, plant, rpm_meas, pos_meas);
  elseif strcmp(scenario, 'replay_attack')
    attack_type = 'replay';
    active = (t >= cfg.attack.replay_start_s);
    attacked = active;
    spoofed = active;
    replayed = active;
    attack_start_s = cfg.attack.replay_start_s;
    attack_end_s = cfg.sim.duration_s;
    [current_meas, rpm_meas, pos_meas, channel, packet_time] = ...
        apply_replay(cfg, t, active, channel_true, n_ch, ...
                     current_meas, rpm_meas, pos_meas, packet_time);
  end

  % --- Packet error model on the observed channel ----------------------
  lin_idx = sub2ind([N n_ch], (1:N)', channel(:));
  snr_sel = snr_db(lin_idx);
  jsr_sel = jsr_db(lin_idx);
  per = 1./(1 + exp((snr_sel - cfg.radio.snr_threshold_db)/ ...
                    cfg.radio.per_slope_db));
  per = min(per, cfg.radio.max_per);
  packet_ok = rand(N,1) > per;

  % --- Telemetry frame -------------------------------------------------
  tm = struct();
  tm.t = t;
  tm.packet_time = packet_time;
  tm.frame_id = (1:N)';
  tm.cmd_voltage_v = plant.v_cmd;
  tm.current_a = current_meas;
  tm.rpm = rpm_meas;
  tm.position_m = pos_meas;
  tm.altitude_m = pos_meas(:,3);
  tm.channel_index = channel;
  tm.hopped_freq_hz = cfg.fhss.base_freq_hz + ...
                      (channel - 1)*cfg.fhss.channel_spacing_hz;
  tm.snr_db = snr_sel;
  tm.jsr_db = jsr_sel;
  tm.packet_ok = logical(packet_ok);
  tm.meta = struct( ...
      'scenario', scenario, ...
      'attack_type', attack_type, ...
      'seed', seed, ...
      'fs', fs, ...
      'hop_rate_hz', cfg.fhss.hop_rate_hz, ...
      'n_channels', n_ch, ...
      'base_freq_hz', cfg.fhss.base_freq_hz, ...
      'channel_spacing_hz', cfg.fhss.channel_spacing_hz, ...
      'duration_s', cfg.sim.duration_s, ...
      'packet_payload_bytes', cfg.radio.packet_payload_bytes, ...
      'config_version', cfg.config_version, ...
      'generator', 'synth_telemetry');

  % --- Ground truth ----------------------------------------------------
  truth = struct();
  truth.scenario = scenario;
  truth.attack_type = attack_type;
  truth.seed = seed;
  truth.config_version = cfg.config_version;
  truth.fs = fs;
  truth.n_samples = N;
  truth.duration_s = cfg.sim.duration_s;
  truth.attack_window_s = [attack_start_s attack_end_s];
  truth.attack_start_s = attack_start_s;
  truth.attack_end_s = attack_end_s;
  truth.attacked = attacked(:);
  truth.spoofed = spoofed(:);
  truth.replayed = replayed(:);
  truth.jammed_channels = jammed_channels;
  truth.jammed = any(jammed_channels, 2);
  truth.jammer_channels = jammer_center;
  truth.spot_channels = cfg.attack.spot_channels(:)';
  truth.snr_no_jam_db = snr_clean;
  truth.snr_db_matrix = snr_db;
  truth.jsr_db = jsr_db;
  truth.channel_true = channel_true;
  truth.freq_true = freq_true;
  truth.channel_observed = channel;
  truth.current_true = plant.current_true;
  truth.rpm_true = plant.rpm_true;
  truth.omega_true = plant.omega_true;
  truth.omega_dot_true = plant.omega_dot_true;
  truth.altitude_true = plant.altitude_true;
  truth.position_true = plant.pos_true;
  truth.cmd_voltage_true = plant.v_cmd;
  truth.packet_time_clean = packet_time_clean;
  truth.notes = scenario_note(scenario);
end


% -------------------------------------------------------------------------
function [channel, freq] = fhss_sequence(cfg, N)
% Block-wise permutation hopping: every block visits all channels once.
  n_ch = cfg.fhss.n_channels;
  n_blocks = ceil(N/n_ch);
  seq = zeros(n_blocks*n_ch, 1);
  for b = 1:n_blocks
    perm = randperm(n_ch);
    seq((b-1)*n_ch + (1:n_ch)) = perm(:);
  end
  channel = seq(1:N);
  freq = cfg.fhss.base_freq_hz + ...
         (channel - 1)*cfg.fhss.channel_spacing_hz;
end

% -------------------------------------------------------------------------
function snr = baseline_snr(cfg, t, N)
% Slow fading + jitter around the baseline link SNR.
  phase = 2*pi*rand();
  snr = cfg.radio.baseline_snr_db ...
      + 1.5*sin(2*pi*0.07*t + phase) ...
      + cfg.radio.snr_fade_std_db*randn(N,1);
  snr = max(snr, cfg.radio.baseline_snr_db - 6);
end

% -------------------------------------------------------------------------
function jsr = ambient_jsr(cfg, t, N, n_ch)
% Low-level ambient jammer-to-signal ratio per channel.
  phase = 2*pi*rand();
  base = cfg.attack.ambient_jsr_db ...
       + 0.8*sin(2*pi*0.11*t + phase) ...
       + 0.5*randn(N,1);
  jsr = repmat(base, 1, n_ch) + 0.35*randn(N, n_ch);
end

% -------------------------------------------------------------------------
function [jsr, jammed, center_out, attack_type] = ...
      apply_jammer(cfg, scenario, t, jsr, idx_window, n_ch)
% Superimpose the RF jammer signature of the requested scenario.
  N = numel(t);
  jammed = false(N, n_ch);
  center_out = zeros(N,1);
  attack_type = 'none';

  switch scenario
    case 'barrage_jamming'
      attack_type = 'barrage';
      ramp = min(1, max(0, (t - cfg.attack.window_s(1))/ ...
                           cfg.attack.barrage_ramp_s));
      ramp = ramp .* double(idx_window);
      jsr = add_jammer_power(jsr, ramp, cfg.attack.barrage_jsr_db);
      jammed = repmat(idx_window, 1, n_ch);

    case 'spot_jamming'
      attack_type = 'spot';
      channels = cfg.attack.spot_channels(:)';
      n_spot = numel(channels);
      spot_mask = false(N, n_spot);
      spot_mask(idx_window, :) = true;
      jsr(:, channels) = add_jammer_power(jsr(:, channels), ...
                                          double(spot_mask), ...
                                          cfg.attack.spot_jsr_db);
      jammed(:, channels) = repmat(idx_window, 1, n_spot);

    case 'sweep_jamming'
      attack_type = 'sweep';
      phase = mod(t/cfg.attack.sweep_period_s, 1);
      tri = 1 - abs(2*phase - 1);              % 0 -> 1 -> 0
      center = 1 + tri*(n_ch - 1);             % fractional channel
      profile = exp(-0.5*(bsxfun(@minus, 1:n_ch, center)/ ...
                          cfg.attack.sweep_width_ch).^2);
      profile(~idx_window, :) = 0;
      jsr = add_jammer_power(jsr, profile, cfg.attack.sweep_jsr_db);
      jammed = profile > exp(-0.5);
      center_out = center .* double(idx_window);
  end
end

% -------------------------------------------------------------------------
function out = add_jammer_power(base_db, amplitude, peak_db)
% Add a jammer in the linear power domain (dB values must not be summed).
  add = zeros(size(amplitude));
  active = amplitude > 0;
  add(active) = 10.^((peak_db + 20*log10(amplitude(active)))/10);
  out = 10*log10(bsxfun(@plus, 10.^(base_db/10), add));
end

% -------------------------------------------------------------------------
function plant = simulate_plant(cfg, t)
% Electromechanical BLDC + propeller + vertical dynamics.
  N = numel(t);
  dt = 1/cfg.sim.fs;
  a = cfg.actuator;
  alpha_el = exp(-a.R*dt/a.L);

  v_cmd = zeros(N,1);
  i_true = zeros(N,1);
  omega_true = zeros(N,1);
  omega_dot = zeros(N,1);
  alt = zeros(N,1);

  z = a.alt_ref_m;
  vz = 0;
  omega = 650;                         % near-hover initial speed [rad/s]
  i_curr = (a.v_trim_v - a.K_e*omega)/a.R;

  x = 12*sin(2*pi*0.031*t) + 0.8*sin(2*pi*0.21*t + 0.3);
  y = 8*cos(2*pi*0.023*t + 0.6) + 0.5*sin(2*pi*0.17*t + 1.2);

  for k = 1:N
    tk = t(k);
    base = a.v_trim_v ...
         + 0.55*sin(2*pi*0.13*tk + 0.3) ...
         + 0.35*sin(2*pi*0.41*tk + 1.1) ...
         + 0.30*sin(2*pi*0.83*tk + 2.0) ...
         + 0.18*sin(2*pi*1.7*tk + 0.4);
    pulse = maneuver_pulse(tk);
    hold_v = a.alt_kp*(a.alt_ref_m - z) - a.alt_kd*vz;
    v = min(max(base + pulse + hold_v, a.v_min_v), a.v_max_v);

    % Exact ZOH solution of the electrical subsystem over one frame.
    % The ESC freewheels instead of regenerating, hence i >= 0.
    i_next = alpha_el*i_curr + ...
             (1 - alpha_el)*(v - a.K_e*omega)/a.R;
    i_next = max(0, i_next);

    % Trapezoidal electromagnetic torque - load torque balance.
    tau_e = a.K_t*0.5*(i_curr + i_next);
    tau_load = a.b*omega + a.b_load*omega*abs(omega) + ...
               a.T_static*tanh(omega/a.omega_eps);
    alpha_mech = (tau_e - tau_load)/a.J;
    omega_next = max(0, omega + dt*alpha_mech);

    % Vertical thrust dynamics with altitude-hold reference.
    thrust = a.K_thrust*omega_next^2;
    az = thrust/a.mass_kg - a.g - a.drag_vertical*vz;
    vz = vz + dt*az;
    z = z + dt*vz;

    v_cmd(k) = v;
    i_true(k) = i_next;
    omega_true(k) = omega_next;
    omega_dot(k) = (omega_next - omega)/dt;
    alt(k) = z;

    omega = omega_next;
    i_curr = i_next;
  end

  plant = struct();
  plant.v_cmd = v_cmd;
  plant.current_true = i_true;
  plant.omega_true = omega_true;
  plant.omega_dot_true = omega_dot;
  plant.rpm_true = omega_true*60/(2*pi)*a.gear_ratio;
  plant.altitude_true = alt;
  plant.pos_true = [x, y, alt];
end

% -------------------------------------------------------------------------
function p = maneuver_pulse(tk)
% Deterministic step/ramp maneuvers that excite the mechanical dynamics.
  windows = [2.5 3.1  0.9;
             6.0 6.5 -1.1;
             10.4 11.0 1.2;
             14.2 14.6 -0.8];
  p = 0;
  for k = 1:size(windows,1)
    if tk >= windows(k,1) && tk < windows(k,2)
      ramp = min(1, (tk - windows(k,1))/0.06);
      p = p + windows(k,3)*ramp;
    end
  end
end


% -------------------------------------------------------------------------
function [current, rpm, pos] = sensor_model(cfg, plant, t, N)
% ACS712 current probe, Hall-effect RPM sensor and 3D GNSS receiver.
  s = cfg.sensors;
  gain = 1 + s.current_gain_std*randn();
  current = gain*plant.current_true + s.current_offset_a + ...
            s.current_noise_a*randn(N,1);
  current = max(current, 0);
  current = s.current_lsb_a*round(current/s.current_lsb_a);

  rpm = plant.rpm_true + s.rpm_noise_rpm*randn(N,1);
  rpm = max(rpm, 0);
  rpm = s.rpm_lsb_rpm*round(rpm/s.rpm_lsb_rpm);

  multipath = s.gnss_multipath_m * ...
      [sin(2*pi*0.23*t + 0.4), ...
       sin(2*pi*0.19*t + 1.3), ...
       sin(2*pi*0.27*t + 2.1)];
  pos = plant.pos_true + repmat(s.gnss_bias_m(:)', N, 1) + ...
        multipath + s.gnss_noise_m*randn(N,3);
  pos = s.gnss_lsb_m*round(pos/s.gnss_lsb_m);
end

% -------------------------------------------------------------------------
function [rpm_out, pos_out] = inject_spoof(cfg, t, plant, rpm_in, pos_in)
% Fake RPM + GNSS injection: the current telemetry is NOT modified, so the
% injected payload contradicts the electromechanical state (detectable).
  rpm_out = rpm_in;
  pos_out = pos_in;
  active = (t >= cfg.attack.spoof_start_s);
  tau = max(0, t - cfg.attack.spoof_start_s);
  ramp = 1 - exp(-tau/cfg.attack.spoof_alt_time_constant_s);

  surge = cfg.attack.spoof_rpm_surge_rpm * ...
          sin(2*pi*cfg.attack.spoof_rpm_surge_hz*tau);
  fake_rpm = cfg.attack.spoof_rpm_gain*plant.rpm_true + ...
             cfg.attack.spoof_rpm_offset_rpm + surge;
  rpm_out(active) = max(0, fake_rpm(active));

  pos_out(active,1) = plant.pos_true(active,1) + ...
                      cfg.attack.spoof_xy_offset_m(1)*ramp(active);
  pos_out(active,2) = plant.pos_true(active,2) + ...
                      cfg.attack.spoof_xy_offset_m(2)*ramp(active);
  pos_out(active,3) = plant.pos_true(active,3) + ...
                      cfg.attack.spoof_alt_offset_m*ramp(active) + ...
                      cfg.attack.spoof_alt_drift_mps*tau(active);
  pos_out(active,:) = cfg.sensors.gnss_lsb_m * ...
      round(pos_out(active,:)/cfg.sensors.gnss_lsb_m);
end

% -------------------------------------------------------------------------
function [cur, rpm_out, pos, ch, ptime] = ...
      apply_replay(cfg, t, active, channel_true, n_ch, ...
                   cur_in, rpm_in, pos_in, ptime_in)
% Cyclic replay of a clean recording: values are copied from the source
% window, each 0.5 s block is time-reversed (phase corruption), the channel
% order is phase-shifted and timestamps get jitter, retrograde steps and
% duplicates (non-monotonic packet_time).
  fs = cfg.sim.fs;
  cur = cur_in;
  rpm_out = rpm_in;
  pos = pos_in;
  ch = channel_true;
  ptime = ptime_in;

  src_all = find(t >= cfg.attack.replay_source_s(1) & ...
                 t <= cfg.attack.replay_source_s(2));
  block = max(1, round(cfg.attack.replay_block_s*fs));
  n_blocks = floor(numel(src_all)/block);
  if n_blocks < 1
    error('synth_telemetry:invalidReplay', ...
          'Replay source window is shorter than one block.');
  end
  src_all = src_all(1:n_blocks*block);
  L = numel(src_all);

  idx = find(active);
  for kk = 1:numel(idx)
    k = idx(kk);
    cycle = mod(kk - 1, L);
    bstart = floor(cycle/block)*block;
    offs = cycle - bstart;
    src = src_all(bstart + (block - offs));   % reversed inside block

    cur(k) = cur_in(src);
    rpm_out(k) = rpm_in(src);
    pos(k,:) = pos_in(src,:);
    ch(k) = 1 + mod(double(channel_true(src)) - 1 + ...
                    cfg.attack.replay_channel_shift, n_ch);

    ptime(k) = t(k) + cfg.attack.replay_timestamp_jitter_s*randn();
    if (mod(kk, cfg.attack.replay_backstep_period) == 0) && (k > 1)
      ptime(k) = ptime(k-1) - cfg.attack.replay_backstep_s;
    end
    if (mod(kk, cfg.attack.replay_duplicate_period) == 0) && (k > 1)
      ptime(k) = ptime(k-1);
    end
  end
end

% -------------------------------------------------------------------------
function note = scenario_note(scenario)
  switch scenario
    case 'nominal'
      note = 'Clean FHSS link with physically consistent actuator telemetry.';
    case 'barrage_jamming'
      note = 'Broadband jammer: all 32 channels lose SNR during the window.';
    case 'spot_jamming'
      note = 'Narrowband jammer locked to the configured spot channels.';
    case 'sweep_jamming'
      note = 'Jammer center sweeps the 32-channel band with a triangular profile.';
    case 'telemetry_spoofing'
      note = 'Fake RPM/GNSS injected while the current sensor stays physical.';
    case 'replay_attack'
      note = 'Stale clean recording replayed with corrupted timestamp/phase order.';
    otherwise
      note = '';
  end
end

