function cfg = default_cfg(overrides)
% DEFAULT_CFG  Central configuration for signal-grammar-anomaly (Phase 1+2).
%
%   CFG = DEFAULT_CFG() returns the validated default configuration shared by
%   the telemetry/FHSS simulator, the adaptive ECCM engine, the future SAX /
%   Markov grammar detector, the CLI and the Monte Carlo benchmark.
%
%   CFG = DEFAULT_CFG(OVERRIDES) recursively merges the fields of the struct
%   OVERRIDES into the defaults before validation, e.g.
%       default_cfg(struct('sim', struct('seed', 42)))
%
%   Timing fields (sim.duration_s, attack.window_s, attack.spoof_start_s,
%   attack.replay_start_s, attack.replay_source_s) are validated jointly, so
%   any duration change must keep the attack schedule consistent. The FHSS
%   hop rate must equal the telemetry frame rate (one hop per frame).
%
%   All physical units are SI unless a field name says otherwise.
%
%   See also SYNTH_TELEMETRY, TEST_ALL.

  if (nargin < 1) || isempty(overrides)
    overrides = struct();
  end
  if ~isstruct(overrides)
    error('default_cfg:invalidOverride', 'OVERRIDES must be a struct.');
  end

  cfg = struct();
  cfg.config_version = '1.2.0-phase3';
  cfg.project = 'signal-grammar-anomaly';

  % --- Simulation -------------------------------------------------------
  cfg.sim.seed = 1337;          % deterministic Monte Carlo seed
  cfg.sim.fs = 100;             % telemetry frame rate [Hz] (= hop rate)
  cfg.sim.duration_s = 20;      % default scenario length [s]

  % --- FHSS radio: NRF24L01-compatible 2.4 GHz ISM band ---------------
  cfg.fhss.n_channels = 32;
  cfg.fhss.base_freq_hz = 2.400e9;
  cfg.fhss.channel_spacing_hz = 1.0e6;
  cfg.fhss.hop_rate_hz = 100;   % one hop / telemetry frame
  cfg.fhss.sequence_mode = 'permutation';
  cfg.fhss.tx_power_dbm = 0;

  % --- Link budget and packet error model ------------------------------
  cfg.radio.baseline_snr_db = 24;
  cfg.radio.snr_fade_std_db = 0.7;
  cfg.radio.snr_jitter_db = 0.3;
  cfg.radio.snr_threshold_db = 8;
  cfg.radio.per_slope_db = 1.4;
  cfg.radio.max_per = 0.995;
  cfg.radio.tx_jitter_std_s = 2.5e-4;
  cfg.radio.packet_payload_bytes = 32;

  % --- Electromechanical actuator (BLDC + propeller) -------------------
  cfg.actuator.J = 2.4e-5;         % rotor + propeller inertia [kg m^2]
  cfg.actuator.b = 1.2e-6;         % viscous friction [N m s/rad]
  cfg.actuator.K_t = 0.0042;       % torque constant [N m/A]
  cfg.actuator.K_e = 0.0042;       % back-EMF constant [V s/rad]
  cfg.actuator.R = 0.12;           % winding resistance [ohm]
  cfg.actuator.L = 2.2e-5;         % winding inductance [H]
  cfg.actuator.b_load = 1.1e-7;    % propeller drag [N m s^2/rad^2]
  cfg.actuator.T_static = 1.2e-4;  % Coulomb friction [N m]
  cfg.actuator.omega_eps = 5;      % Coulomb smoothing [rad/s]
  cfg.actuator.gear_ratio = 1.0;
  cfg.actuator.mass_kg = 0.62;
  cfg.actuator.g = 9.80665;
  cfg.actuator.K_thrust = 1.44e-5; % [N s^2/rad^2], hover near 650 rad/s
  cfg.actuator.drag_vertical = 0.9;% mass-normalized vertical drag [1/s]
  cfg.actuator.v_trim_v = 4.2;     % hover trim voltage [V]
  cfg.actuator.v_min_v = 0.5;
  cfg.actuator.v_max_v = 8.5;
  cfg.actuator.alt_ref_m = 30;     % altitude-hold reference [m]
  cfg.actuator.alt_kp = 0.55;      % [V/m]
  cfg.actuator.alt_kd = 0.95;      % [V/(m/s)]

  % --- Sensor models: ACS712 current, Hall RPM, GNSS -------------------
  cfg.sensors.current_noise_a = 0.02;
  cfg.sensors.current_offset_a = 0.008;
  cfg.sensors.current_gain_std = 0.003;
  cfg.sensors.current_lsb_a = 0.005;
  cfg.sensors.rpm_noise_rpm = 2.5;
  cfg.sensors.rpm_lsb_rpm = 1.0;
  cfg.sensors.gnss_noise_m = 0.02;
  cfg.sensors.gnss_bias_m = [0.03; -0.02; 0.04];
  cfg.sensors.gnss_multipath_m = 0.03;
  cfg.sensors.gnss_lsb_m = 0.001;

  % --- Attack library (Phase 1) ----------------------------------------
  cfg.scenarios = {'nominal', 'barrage_jamming', 'spot_jamming', ...
                   'sweep_jamming', 'telemetry_spoofing', 'replay_attack'};
  cfg.attack.window_s = [4 16];
  cfg.attack.ambient_jsr_db = -12;

  cfg.attack.barrage_jsr_db = 18;
  cfg.attack.barrage_ramp_s = 0.6;

  cfg.attack.spot_channels = [4 5 6 20 21];
  cfg.attack.spot_jsr_db = 22;

  cfg.attack.sweep_period_s = 3.0;
  cfg.attack.sweep_jsr_db = 20;
  cfg.attack.sweep_width_ch = 1.2;

  cfg.attack.spoof_start_s = 8;
  cfg.attack.spoof_rpm_gain = 1.32;
  cfg.attack.spoof_rpm_offset_rpm = 150;
  cfg.attack.spoof_rpm_surge_rpm = 260;
  cfg.attack.spoof_rpm_surge_hz = 1.7;
  cfg.attack.spoof_alt_offset_m = 2.5;
  cfg.attack.spoof_alt_drift_mps = 0.8;
  cfg.attack.spoof_alt_time_constant_s = 0.6;
  cfg.attack.spoof_xy_offset_m = [2.5; -1.6];

  cfg.attack.replay_start_s = 7;
  cfg.attack.replay_source_s = [1.0 5.0];
  cfg.attack.replay_block_s = 0.5;
  cfg.attack.replay_channel_shift = 7;
  cfg.attack.replay_timestamp_jitter_s = 4e-3;
  cfg.attack.replay_backstep_period = 41;
  cfg.attack.replay_backstep_s = 2e-3;
  cfg.attack.replay_duplicate_period = 53;

  % --- Phase 2: adaptive FHSS ECCM and jammer classification -----------
  cfg.eccm.fixed_channel = 4;          % legacy fixed-frequency baseline
  cfg.eccm.est_window_hops = 3;        % per-channel visits in the SNR/PER MA
  cfg.eccm.recovery_hops = 48;         % cooldown after the last threshold hit
  cfg.eccm.min_active_channels = 6;    % graceful-degradation floor
  cfg.eccm.classifier_window_s = 0.5;  % detection smoothing window
  cfg.eccm.classifier_min_frames = 20; % minimum evidence for a jammer
  cfg.eccm.classifier_hit_fraction = 0.5;
  cfg.eccm.classifier_channel_min_ratio = 0.02;
  cfg.eccm.barrage_spread_ratio = 0.5;
  cfg.eccm.sweep_stability_max = 0.5;
  cfg.eccm.sweep_drift_ch_per_s = 8.0;

  % --- Phase 3: physical residuals + SAX/Markov grammar detector --------
  cfg.grammar.sax_alphabet = 6;        % 'a'..'f' Gaussian SAX symbols
  cfg.grammar.paa_segments = 8;        % PAA symbols per word
  cfg.grammar.word_window_s = 2.0;     % sliding SAX word length [s]
  cfg.grammar.window_hop_s = 0.1;      % SAX window advance [s]
  cfg.grammar.ngram_order = 3;         % Markov context + next symbol
  cfg.grammar.calibration_s = 3.0;     % initial nominal calibration [s]
  cfg.grammar.laplace_alpha = 1.0;     % Dirichlet/add-k smoothing
  cfg.grammar.derivative_smooth_s = 0.05; % causal derivative averaging [s]
  cfg.grammar.z_clip = 6.0;            % residual z-score clipping
  cfg.grammar.physical_warn_z = 15.0;  % physical-consistency threshold
  cfg.grammar.surprise_warn = 4.5;     % grammar surprise threshold [bit]
  cfg.grammar.anomaly_warn = 1.0;      % combined dimensionless threshold
  cfg.grammar.min_event_s = 0.20;      % minimum sustained attack evidence
  cfg.grammar.event_gap_s = 0.30;      % bridge short evidence gaps
  cfg.grammar.replay_stale_min_lag_s = 1.0;
  cfg.grammar.replay_stale_max_lag_s = 6.0;
  cfg.grammar.replay_stale_tol_lsb = 0.5;
  cfg.grammar.replay_stale_fraction = 0.25;
  cfg.grammar.replay_phase_fraction = 0.30;
  cfg.grammar.replay_min_frames = 20;
  cfg.grammar.replay_min_timestamp_violations = 5;
  cfg.grammar.jamming_loss_fraction = 0.10;
  cfg.grammar.jamming_min_frames = 20;
  cfg.grammar.jamming_guard_s = 0.75;
  cfg.grammar.spoof_min_frames = 20;

  % --- Detection thresholds -------------------------------------------
  cfg.thresholds.snr_min_db = 10;
  cfg.thresholds.jsr_warn_db = 6;
  cfg.thresholds.jsr_jam_db = 12;
  cfg.thresholds.rpm_residual_warn = 120;      % [rpm]
  cfg.thresholds.position_residual_warn = 1.0; % [m]
  cfg.thresholds.surprise_warn = 4.5;          % [nats]
  cfg.thresholds.fpr_target = 0.02;

  cfg = merge_struct(cfg, overrides);
  cfg = validate_cfg(cfg);
end

% -------------------------------------------------------------------------
function out = merge_struct(base, over)
% Recursively merge OVER into BASE (OVER wins on leaf fields).
  out = base;
  names = fieldnames(over);
  for k = 1:numel(names)
    name = names{k};
    if isfield(base, name) && isstruct(base.(name)) && isstruct(over.(name))
      out.(name) = merge_struct(base.(name), over.(name));
    else
      out.(name) = over.(name);
    end
  end
end

% -------------------------------------------------------------------------
function cfg = validate_cfg(cfg)
% Validate the merged configuration and normalise dependent fields.
  if ~any(strcmp(cfg.fhss.sequence_mode, {'permutation', 'lfsr'}))
    error('default_cfg:invalidConfig', ...
          'fhss.sequence_mode must be ''permutation'' or ''lfsr''.');
  end
  check(cfg.fhss.n_channels == fix(cfg.fhss.n_channels) && ...
        cfg.fhss.n_channels >= 2, 'fhss.n_channels must be an integer >= 2.');
  check(cfg.fhss.base_freq_hz >= 2.400e9, ...
        'fhss.base_freq_hz must be inside the 2.4 GHz ISM band.');
  upper_hz = cfg.fhss.base_freq_hz + ...
             (cfg.fhss.n_channels - 1)*cfg.fhss.channel_spacing_hz;
  check(cfg.fhss.channel_spacing_hz > 0 && upper_hz <= 2.4835e9 + 1, ...
        'FHSS channel plan exceeds the 2.4835 GHz ISM upper edge.');
  check(cfg.sim.fs > 0 && cfg.sim.duration_s > 0, ...
        'sim.fs and sim.duration_s must be positive.');
  check(cfg.sim.seed >= 0 && cfg.sim.seed == fix(cfg.sim.seed), ...
        'sim.seed must be a non-negative integer.');
  check(cfg.fhss.hop_rate_hz > 0, 'fhss.hop_rate_hz must be positive.');
  check(abs(cfg.fhss.hop_rate_hz - cfg.sim.fs) < 1e-9, ...
        'fhss.hop_rate_hz must equal sim.fs (one hop per telemetry frame).');

  % Electromechanical constants.
  positive = {'J', 'b', 'K_t', 'K_e', 'R', 'L', 'b_load', 'T_static', ...
              'omega_eps', 'gear_ratio', 'mass_kg', 'g', 'K_thrust', ...
              'v_trim_v', 'v_max_v'};
  for k = 1:numel(positive)
    check(isscalar(cfg.actuator.(positive{k})) && cfg.actuator.(positive{k}) > 0, ...
          sprintf('actuator.%s must be a positive scalar.', positive{k}));
  end
  check(cfg.actuator.v_min_v > 0 && cfg.actuator.v_min_v < cfg.actuator.v_trim_v && ...
        cfg.actuator.v_trim_v < cfg.actuator.v_max_v, ...
        'Actuator voltage limits must satisfy 0 < v_min < v_trim < v_max.');
  check(cfg.actuator.alt_kp >= 0 && cfg.actuator.alt_kd >= 0, ...
        'Altitude-hold gains must be non-negative.');

  % Sensor noise levels.
  sensor_fields = {'current_noise_a', 'current_offset_a', 'current_gain_std', ...
                   'current_lsb_a', 'rpm_noise_rpm', 'rpm_lsb_rpm', ...
                   'gnss_noise_m', 'gnss_multipath_m', 'gnss_lsb_m'};
  for k = 1:numel(sensor_fields)
    value = cfg.sensors.(sensor_fields{k});
    check(isscalar(value) && value >= 0, ...
          sprintf('sensors.%s must be a non-negative scalar.', sensor_fields{k}));
  end
  check(numel(cfg.sensors.gnss_bias_m) == 3, ...
        'sensors.gnss_bias_m must be a 3-element vector.');


  % Scenario / attack consistency.
  required = {'nominal', 'barrage_jamming', 'spot_jamming', ...
              'sweep_jamming', 'telemetry_spoofing', 'replay_attack'};
  for k = 1:numel(required)
    check(any(strcmp(required{k}, cfg.scenarios)), ...
          sprintf('scenarios must contain "%s".', required{k}));
  end
  win = cfg.attack.window_s;
  check(numel(win) == 2 && win(1) >= 0 && win(1) < win(2) && ...
        win(2) <= cfg.sim.duration_s, ...
        'attack.window_s must be [start end] inside the scenario duration.');
  spot = cfg.attack.spot_channels(:);
  check(~isempty(spot) && all(spot == fix(spot)) && ...
        all(spot >= 1) && all(spot <= cfg.fhss.n_channels), ...
        'attack.spot_channels must be valid integer FHSS channels.');
  check(numel(unique(spot)) == numel(spot), ...
        'attack.spot_channels must not contain duplicates.');
  check(cfg.attack.barrage_jsr_db > 0 && cfg.attack.barrage_ramp_s > 0, ...
        'Barrage JSR and ramp must be positive.');
  check(cfg.attack.spot_jsr_db > 0, 'Spot JSR must be positive.');
  check(cfg.attack.sweep_period_s > 0 && cfg.attack.sweep_jsr_db > 0 && ...
        cfg.attack.sweep_width_ch > 0, 'Sweep parameters must be positive.');
  check(cfg.attack.spoof_start_s >= 0 && ...
        cfg.attack.spoof_start_s < cfg.sim.duration_s, ...
        'attack.spoof_start_s must be inside the scenario duration.');
  payload_nonneg = {'spoof_rpm_surge_rpm', 'spoof_alt_offset_m', ...
                    'spoof_alt_time_constant_s'};
  for k = 1:numel(payload_nonneg)
    check(cfg.attack.(payload_nonneg{k}) >= 0, ...
          sprintf('attack.%s must be non-negative.', payload_nonneg{k}));
  end
  check(numel(cfg.attack.spoof_xy_offset_m) == 2, ...
        'attack.spoof_xy_offset_m must be a 2-element vector.');
  check(isscalar(cfg.attack.spoof_rpm_gain) && ...
        cfg.attack.spoof_rpm_gain > 0, ...
        'attack.spoof_rpm_gain must be a positive scalar.');
  check(isscalar(cfg.attack.spoof_rpm_offset_rpm) && ...
        isfinite(cfg.attack.spoof_rpm_offset_rpm) && ...
        isscalar(cfg.attack.spoof_alt_drift_mps) && ...
        isfinite(cfg.attack.spoof_alt_drift_mps), ...
        'Spoofing offsets/drift must be finite scalars.');
  src = cfg.attack.replay_source_s;
  check(numel(src) == 2 && src(1) >= 0 && src(1) < src(2) && ...
        src(2) < cfg.attack.replay_start_s, ...
        'attack.replay_source_s must precede attack.replay_start_s.');
  check(cfg.attack.replay_start_s < cfg.sim.duration_s, ...
        'attack.replay_start_s must be inside the scenario duration.');
  check(cfg.attack.replay_channel_shift >= 0 && ...
        cfg.attack.replay_channel_shift == ...
        fix(cfg.attack.replay_channel_shift), ...
        'attack.replay_channel_shift must be a non-negative integer.');
  check(cfg.attack.replay_block_s > 0 && ...
        cfg.attack.replay_block_s*cfg.sim.fs >= 1, ...
        'attack.replay_block_s must cover at least one sample.');
  check(cfg.attack.replay_timestamp_jitter_s >= 0 && ...
        cfg.attack.replay_backstep_period >= 2 && ...
        cfg.attack.replay_backstep_s > 0 && ...
        cfg.attack.replay_duplicate_period >= 2, ...
        'Replay timestamp corruption parameters are invalid.');

  % ECCM / jammer classifier (Phase 2).
  check(cfg.eccm.fixed_channel == fix(cfg.eccm.fixed_channel) && ...
        cfg.eccm.fixed_channel >= 1 && ...
        cfg.eccm.fixed_channel <= cfg.fhss.n_channels, ...
        'eccm.fixed_channel must be a valid FHSS channel.');
  check(cfg.eccm.est_window_hops == fix(cfg.eccm.est_window_hops) && ...
        cfg.eccm.est_window_hops >= 1, ...
        'eccm.est_window_hops must be an integer >= 1.');
  check(cfg.eccm.recovery_hops == fix(cfg.eccm.recovery_hops) && ...
        cfg.eccm.recovery_hops >= 1, ...
        'eccm.recovery_hops must be an integer >= 1.');
  check(cfg.eccm.min_active_channels == ...
        fix(cfg.eccm.min_active_channels) && ...
        cfg.eccm.min_active_channels >= 1 && ...
        cfg.eccm.min_active_channels <= cfg.fhss.n_channels, ...
        'eccm.min_active_channels must be in [1, n_channels].');
  check(cfg.eccm.classifier_window_s > 0 && ...
        cfg.eccm.classifier_min_frames >= 1 && ...
        cfg.eccm.classifier_min_frames == ...
        fix(cfg.eccm.classifier_min_frames), ...
        'ECCM classifier timing parameters are invalid.');
  check(cfg.eccm.classifier_hit_fraction > 0 && ...
        cfg.eccm.classifier_hit_fraction < 1, ...
        'eccm.classifier_hit_fraction must be in (0, 1).');
  check(cfg.eccm.classifier_channel_min_ratio > 0 && ...
        cfg.eccm.classifier_channel_min_ratio <= 1, ...
        'eccm.classifier_channel_min_ratio must be in (0, 1].');
  check(cfg.eccm.barrage_spread_ratio > 0 && ...
        cfg.eccm.barrage_spread_ratio < 1, ...
        'eccm.barrage_spread_ratio must be in (0, 1).');
  check(cfg.eccm.sweep_stability_max >= 0 && ...
        cfg.eccm.sweep_stability_max <= 1 && ...
        cfg.eccm.sweep_drift_ch_per_s > 0, ...
        'ECCM sweep classification thresholds are invalid.');

  % Grammar and detector thresholds (Phase 3).
  check(cfg.grammar.sax_alphabet == fix(cfg.grammar.sax_alphabet) && ...
        cfg.grammar.sax_alphabet >= 3 && cfg.grammar.sax_alphabet <= 10, ...
        'grammar.sax_alphabet must be an integer in [3, 10].');
  check(cfg.grammar.paa_segments >= 2 && ...
        cfg.grammar.paa_segments == fix(cfg.grammar.paa_segments), ...
        'grammar.paa_segments must be an integer >= 2.');
  check(cfg.grammar.word_window_s > 0 && cfg.grammar.window_hop_s > 0 && ...
        cfg.grammar.window_hop_s <= cfg.grammar.word_window_s, ...
        'grammar word window and hop must satisfy 0 < hop <= window.');
  check(cfg.grammar.paa_segments <= ...
        round(cfg.grammar.word_window_s*cfg.sim.fs), ...
        'grammar.paa_segments must fit inside one SAX window.');
  check(cfg.grammar.ngram_order >= 2 && ...
        cfg.grammar.ngram_order == fix(cfg.grammar.ngram_order) && ...
        cfg.grammar.ngram_order <= 5, ...
        'grammar.ngram_order must be an integer in [2, 5].');
  check(cfg.grammar.calibration_s >= ...
        cfg.grammar.word_window_s + cfg.grammar.window_hop_s && ...
        cfg.grammar.calibration_s < cfg.sim.duration_s, ...
        'grammar.calibration_s must fit a calibration word and precede the scenario end.');
  check(isfinite(cfg.grammar.laplace_alpha) && ...
        cfg.grammar.laplace_alpha > 0, ...
        'grammar.laplace_alpha must be positive.');
  check(cfg.grammar.derivative_smooth_s >= 0 && ...
        cfg.grammar.derivative_smooth_s < cfg.sim.duration_s, ...
        'grammar.derivative_smooth_s must be non-negative and inside the scenario.');
  check(cfg.grammar.z_clip > 0 && cfg.grammar.physical_warn_z > 0 && ...
        cfg.grammar.surprise_warn > 0 && cfg.grammar.anomaly_warn > 0, ...
        'grammar score/clipping thresholds must be positive.');
  check(cfg.grammar.min_event_s > 0 && cfg.grammar.event_gap_s >= 0, ...
        'grammar event duration/gap settings are invalid.');
  check(cfg.grammar.replay_stale_min_lag_s >= 0 && ...
        cfg.grammar.replay_stale_max_lag_s > ...
        cfg.grammar.replay_stale_min_lag_s && ...
        cfg.grammar.replay_stale_max_lag_s <= cfg.sim.duration_s, ...
        'grammar stale-payload lag bounds are invalid.');
  check(cfg.grammar.replay_stale_tol_lsb >= 0 && ...
        cfg.grammar.replay_stale_fraction > 0 && ...
        cfg.grammar.replay_stale_fraction <= 1 && ...
        cfg.grammar.replay_phase_fraction > 0 && ...
        cfg.grammar.replay_phase_fraction <= 1, ...
        'grammar replay evidence thresholds must lie in (0, 1].');
  check(cfg.grammar.replay_min_frames >= 1 && ...
        cfg.grammar.replay_min_frames == fix(cfg.grammar.replay_min_frames) && ...
        cfg.grammar.replay_min_timestamp_violations >= 1 && ...
        cfg.grammar.replay_min_timestamp_violations == ...
        fix(cfg.grammar.replay_min_timestamp_violations) && ...
        cfg.grammar.spoof_min_frames >= 1 && ...
        cfg.grammar.spoof_min_frames == fix(cfg.grammar.spoof_min_frames), ...
        'grammar minimum frame counts must be positive integers.');
  check(cfg.grammar.jamming_loss_fraction > 0 && ...
        cfg.grammar.jamming_loss_fraction <= 1 && ...
        cfg.grammar.jamming_min_frames >= 1 && ...
        cfg.grammar.jamming_min_frames == fix(cfg.grammar.jamming_min_frames) && ...
        cfg.grammar.jamming_guard_s >= 0, ...
        'grammar jamming guard configuration is invalid.');
  check(cfg.thresholds.snr_min_db < cfg.radio.baseline_snr_db, ...
        'thresholds.snr_min_db must be below the baseline SNR.');
  check(cfg.thresholds.jsr_warn_db < cfg.thresholds.jsr_jam_db, ...
        'thresholds.jsr_warn_db must be below thresholds.jsr_jam_db.');
  check(cfg.thresholds.fpr_target > 0 && cfg.thresholds.fpr_target < 1, ...
        'thresholds.fpr_target must be in (0, 1).');
end

% -------------------------------------------------------------------------
function check(condition, message)
  if ~condition
    error('default_cfg:invalidConfig', '%s', message);
  end
end

