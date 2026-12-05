extends Node

# Procedural Sound Synthesizer Singleton

func play_synth_beep(frequency: float, duration: float, volume_db: float = 0.0, type: String = "sine"):
	var sample_rate = 44100
	var num_samples = int(sample_rate * duration)
	var buffer = PackedByteArray()
	buffer.resize(num_samples * 2)
	
	for i in range(num_samples):
		var t = float(i) / sample_rate
		var val = 0.0
		
		if type == "sine":
			val = sin(2.0 * PI * frequency * t)
		elif type == "square":
			val = 1.0 if sin(2.0 * PI * frequency * t) >= 0.0 else -1.0
		elif type == "sawtooth":
			val = 2.0 * (t * frequency - floor(0.5 + t * frequency))
			
		var envelope = 1.0
		if t < 0.005:
			envelope = t / 0.005
		elif t > duration - 0.01:
			envelope = (duration - t) / 0.01
			
		var sample = int(val * envelope * 16384)
		buffer.encode_s16(i * 2, sample)
		
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = buffer
	
	var player = AudioStreamPlayer.new()
	add_child(player)
	player.volume_db = volume_db
	player.stream = stream
	player.play()
	player.finished.connect(player.queue_free)

func play_click_sound():
	play_synth_beep(880.0, 0.04, -6.0)

func play_attack_sound():
	var sample_rate = 44100
	var duration = 0.15
	var num_samples = int(sample_rate * duration)
	var buffer = PackedByteArray()
	buffer.resize(num_samples * 2)
	
	var phase = 0.0
	for i in range(num_samples):
		var t = float(i) / sample_rate
		var freq = lerp(600.0, 150.0, t / duration)
		phase += 2.0 * PI * freq / sample_rate
		
		var val_sine = sin(phase)
		var val_saw = 2.0 * (phase / (2.0 * PI) - floor(0.5 + phase / (2.0 * PI)))
		var val = 0.7 * val_sine + 0.3 * val_saw
		
		var envelope = 1.0 - (t / duration)
		var sample = int(val * envelope * 12000)
		buffer.encode_s16(i * 2, sample)
		
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = buffer
	
	var player = AudioStreamPlayer.new()
	add_child(player)
	player.volume_db = -8.0
	player.stream = stream
	player.play()
	player.finished.connect(player.queue_free)

func play_capture_sound():
	var sample_rate = 44100
	var duration = 0.35
	var num_samples = int(sample_rate * duration)
	var buffer = PackedByteArray()
	buffer.resize(num_samples * 2)
	
	var phase1 = 0.0
	var phase2 = 0.0
	var phase3 = 0.0
	
	for i in range(num_samples):
		var t = float(i) / sample_rate
		var val = 0.0
		if t >= 0.0:
			phase1 += 2.0 * PI * 523.25 / sample_rate
			var env = exp(-5.0 * t)
			val += sin(phase1) * env
		if t >= 0.08:
			phase2 += 2.0 * PI * 659.25 / sample_rate
			var env = exp(-5.0 * (t - 0.08))
			val += sin(phase2) * env
		if t >= 0.16:
			phase3 += 2.0 * PI * 783.99 / sample_rate
			var env = exp(-5.0 * (t - 0.16))
			val += sin(phase3) * env
			
		var envelope = 1.0
		if t > duration - 0.02:
			envelope = (duration - t) / 0.02
			
		var sample = int(clamp(val * 0.4, -1.0, 1.0) * envelope * 16384)
		buffer.encode_s16(i * 2, sample)
		
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = buffer
	
	var player = AudioStreamPlayer.new()
	add_child(player)
	player.volume_db = -4.0
	player.stream = stream
	player.play()
	player.finished.connect(player.queue_free)

func play_victory_sound():
	var notes = [523.25, 659.25, 783.99, 1046.50]
	var note_duration = 0.12
	var sample_rate = 44100
	var duration = note_duration * notes.size() + 0.3
	var num_samples = int(sample_rate * duration)
	var buffer = PackedByteArray()
	buffer.resize(num_samples * 2)
	
	var phase = 0.0
	for i in range(num_samples):
		var t = float(i) / sample_rate
		var note_idx = int(t / note_duration)
		if note_idx >= notes.size():
			note_idx = notes.size() - 1
			
		var freq = notes[note_idx]
		phase += 2.0 * PI * freq / sample_rate
		var val = sin(phase)
		
		var envelope = 1.0
		if t > duration - 0.05:
			envelope = (duration - t) / 0.05
			
		var sample = int(val * envelope * 16384)
		buffer.encode_s16(i * 2, sample)
		
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = buffer
	
	var player = AudioStreamPlayer.new()
	add_child(player)
	player.volume_db = -2.0
	player.stream = stream
	player.play()
	player.finished.connect(player.queue_free)

func play_defeat_sound():
	var sample_rate = 44100
	var duration = 0.8
	var num_samples = int(sample_rate * duration)
	var buffer = PackedByteArray()
	buffer.resize(num_samples * 2)
	
	var phase = 0.0
	for i in range(num_samples):
		var t = float(i) / sample_rate
		var freq = 392.00
		if t > 0.2: freq = 311.13
		if t > 0.4: freq = 293.66
		if t > 0.6: freq = 261.63
		
		phase += 2.0 * PI * freq / sample_rate
		var val = sin(phase)
		
		var envelope = 1.0 - (t / duration)
		var sample = int(val * envelope * 16384)
		buffer.encode_s16(i * 2, sample)
		
	var stream = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.data = buffer
	
	var player = AudioStreamPlayer.new()
	add_child(player)
	player.volume_db = -2.0
	player.stream = stream
	player.play()
	player.finished.connect(player.queue_free)
