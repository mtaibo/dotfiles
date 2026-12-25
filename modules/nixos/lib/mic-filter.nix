# The chain every headset mic goes through, as a PipeWire filter-chain
# module: it records from `target` and gives games and Discord a new source,
# `description`. The capture side is passive, so the real mic only opens
# while something records.
#
#   high-pass 90 Hz   breath, bumps on the cable and room rumble
#   RNNoise           keyboard, fans and the room; no voice gate, which at
#                     50 % muted every frame that wasn't clearly voice and
#                     cut words off (the game or Discord decides when
#                     someone is talking)
#   compressor        a voice swings 20 dB between loud and quiet words;
#                     this brings the quiet ones up and holds the loud ones
#   limiter           nothing goes past -1 dB, so a shout never clips
{ pkgs, name, description, target }: {
  "context.modules" = [{
    name = "libpipewire-module-filter-chain";
    args = {
      "node.description" = description;
      "media.name" = description;
      "filter.graph" = {
        nodes = [
          {
            type = "builtin";
            name = "highpass";
            label = "bq_highpass";
            control = { "Freq" = 90.0; "Q" = 0.707; };
          }
          {
            type = "ladspa";
            name = "rnnoise";
            plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/librnnoise_ladspa.so";
            label = "noise_suppressor_mono";
            control = {
              "VAD Threshold (%)" = 0.0;
              "VAD Grace Period (ms)" = 200;
              "Retroactive VAD Grace (ms)" = 0;
            };
          }
          {
            type = "ladspa";
            name = "compressor";
            plugin = "${pkgs.ladspaPlugins}/lib/ladspa/sc4m_1916.so";
            label = "sc4m";
            control = {
              "RMS/peak" = 0.0;
              "Attack time (ms)" = 5.0;
              "Release time (ms)" = 150.0;
              "Threshold level (dB)" = -30.0;
              "Ratio (1:n)" = 4.0;
              "Knee radius (dB)" = 6.0;
              "Makeup gain (dB)" = 12.0;
            };
          }
          {
            type = "ladspa";
            name = "limiter";
            plugin = "${pkgs.ladspaPlugins}/lib/ladspa/fast_lookahead_limiter_1913.so";
            label = "fastLookaheadLimiter";
            control = {
              "Input gain (dB)" = 0.0;
              "Limit (dB)" = -1.0;
              "Release time (s)" = 0.1;
            };
          }
        ];
        links = [
          { output = "highpass:Out"; input = "rnnoise:Input"; }
          { output = "rnnoise:Output"; input = "compressor:Input"; }
          { output = "compressor:Output"; input = "limiter:Input 1"; }
        ];
        inputs = [ "highpass:In" ];
        outputs = [ "limiter:Output 1" ];
      };
      "audio.rate" = 48000;
      "audio.position" = [ "MONO" ];
      "capture.props" = {
        "node.name" = "capture.${name}";
        "node.passive" = true;
        "target.object" = target;
      };
      "playback.props" = {
        "node.name" = name;
        "media.class" = "Audio/Source";
        "priority.session" = 3000;
      };
    };
  }];
}
