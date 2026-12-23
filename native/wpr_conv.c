/* WPR OHOS: minimal WMA (ASF) -> OGG Vorbis transcoder using a stripped FFmpeg.
 * Exported: int wpr_convert_wma_to_ogg(const char *inPath, const char *outPath)  (0 = ok)
 */
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <libavutil/channel_layout.h>
#include <libavutil/audio_fifo.h>
#include <libavutil/error.h>
#include <libswresample/swresample.h>
#include <stdio.h>
#include <string.h>

static int drain_encoder(AVFormatContext *ofmt, AVCodecContext *enc, AVStream *st)
{
    AVPacket *pkt = av_packet_alloc();
    if (!pkt) return AVERROR(ENOMEM);
    for (;;) {
        int r = avcodec_receive_packet(enc, pkt);
        if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) { av_packet_free(&pkt); return 0; }
        if (r < 0) { av_packet_free(&pkt); return r; }
        av_packet_rescale_ts(pkt, enc->time_base, st->time_base);
        pkt->stream_index = st->index;
        r = av_interleaved_write_frame(ofmt, pkt);
        av_packet_unref(pkt);
        if (r < 0) { av_packet_free(&pkt); return r; }
    }
}

static int encode_chunk(AVFormatContext *ofmt, AVCodecContext *enc, AVStream *st,
                        AVAudioFifo *fifo, AVFrame *frame, int frame_size, int64_t *pts)
{
    int got = av_audio_fifo_read(fifo, (void **)frame->data, frame_size);
    if (got < frame_size) return AVERROR(EINVAL);
    av_frame_make_writable(frame);
    frame->nb_samples = frame_size;
    frame->pts = *pts;
    *pts += frame_size;
    int r = avcodec_send_frame(enc, frame);
    if (r < 0) return r;
    return drain_encoder(ofmt, enc, st);
}

__attribute__((visibility("default")))
int wpr_convert_wma_to_ogg(const char *inPath, const char *outPath)
{
    int ret = 0;
    AVFormatContext *ifmt = NULL, *ofmt = NULL;
    AVCodecContext *dec = NULL, *enc = NULL;
    AVStream *ost = NULL;
    SwrContext *swr = NULL;
    AVAudioFifo *fifo = NULL;
    AVFrame *dframe = NULL, *eframe = NULL;
    AVPacket *pkt = NULL;
    uint8_t **cvt = NULL;
    int cvt_cap = 0;

    if ((ret = avformat_open_input(&ifmt, inPath, NULL, NULL)) < 0) goto end;
    if ((ret = avformat_find_stream_info(ifmt, NULL)) < 0) goto end;
    int aidx = av_find_best_stream(ifmt, AVMEDIA_TYPE_AUDIO, -1, -1, NULL, 0);
    if (aidx < 0) { ret = aidx; goto end; }
    AVStream *ist = ifmt->streams[aidx];
    const AVCodec *dcodec = avcodec_find_decoder(ist->codecpar->codec_id);
    if (!dcodec) { ret = AVERROR_DECODER_NOT_FOUND; goto end; }
    dec = avcodec_alloc_context3(dcodec);
    avcodec_parameters_to_context(dec, ist->codecpar);
    if ((ret = avcodec_open2(dec, dcodec, NULL)) < 0) goto end;

    int nch = dec->ch_layout.nb_channels;
    if (nch <= 0 || nch > 2) { ret = AVERROR(EINVAL); goto end; }
    AVChannelLayout in_layout, out_layout;
    av_channel_layout_default(&in_layout, nch);
    av_channel_layout_default(&out_layout, nch);
    if (dec->ch_layout.order != AV_CHANNEL_ORDER_UNSPEC)
        av_channel_layout_copy(&in_layout, &dec->ch_layout);

    if ((ret = avformat_alloc_output_context2(&ofmt, NULL, "ogg", outPath)) < 0) goto end;
    const AVCodec *ecodec = avcodec_find_encoder(AV_CODEC_ID_VORBIS);
    if (!ecodec) { ret = AVERROR_ENCODER_NOT_FOUND; goto end; }
    ost = avformat_new_stream(ofmt, NULL);
    if (!ost) { ret = AVERROR(ENOMEM); goto end; }
    enc = avcodec_alloc_context3(ecodec);
    enc->sample_rate = dec->sample_rate;
    enc->sample_fmt = AV_SAMPLE_FMT_FLTP;
    av_channel_layout_copy(&enc->ch_layout, &out_layout);
    enc->time_base = (AVRational){ 1, enc->sample_rate };
    enc->strict_std_compliance = FF_COMPLIANCE_EXPERIMENTAL;
    if ((ret = avcodec_open2(enc, ecodec, NULL)) < 0) goto end;
    if ((ret = avcodec_parameters_from_context(ost->codecpar, enc)) < 0) goto end;
    ost->time_base = enc->time_base;

    if ((ret = swr_alloc_set_opts2(&swr, &out_layout, AV_SAMPLE_FMT_FLTP, dec->sample_rate,
                                   &in_layout, dec->sample_fmt, dec->sample_rate, 0, NULL)) < 0) goto end;
    if ((ret = swr_init(swr)) < 0) goto end;

    if (!(ofmt->oformat->flags & AVFMT_NOFILE)) {
        if ((ret = avio_open(&ofmt->pb, outPath, AVIO_FLAG_WRITE)) < 0) goto end;
    }
    if ((ret = avformat_write_header(ofmt, NULL)) < 0) goto end;

    int frame_size = enc->frame_size > 0 ? enc->frame_size : 4096;
    fifo = av_audio_fifo_alloc(AV_SAMPLE_FMT_FLTP, nch, frame_size);
    eframe = av_frame_alloc();
    eframe->format = AV_SAMPLE_FMT_FLTP;
    eframe->sample_rate = enc->sample_rate;
    eframe->nb_samples = frame_size;
    av_channel_layout_copy(&eframe->ch_layout, &out_layout);
    if ((ret = av_frame_get_buffer(eframe, 0)) < 0) goto end;
    dframe = av_frame_alloc();
    pkt = av_packet_alloc();
    int64_t pts = 0;

    for (;;) {
        ret = av_read_frame(ifmt, pkt);
        if (ret == AVERROR_EOF) break;
        if (ret < 0) goto end;
        if (pkt->stream_index == aidx) {
            ret = avcodec_send_packet(dec, pkt);
            av_packet_unref(pkt);
            if (ret < 0 && ret != AVERROR(EAGAIN)) goto end;
            while ((ret = avcodec_receive_frame(dec, dframe)) == 0) {
                int cap = dframe->nb_samples + 256;
                if (cap > cvt_cap) {
                    if (cvt) { av_freep(&cvt[0]); av_freep(&cvt); }
                    if ((ret = av_samples_alloc_array_and_samples(&cvt, NULL, nch, cap, AV_SAMPLE_FMT_FLTP, 0)) < 0) goto end;
                    cvt_cap = cap;
                }
                int out_nb = swr_convert(swr, cvt, cap, (const uint8_t **)dframe->extended_data, dframe->nb_samples);
                if (out_nb < 0) { ret = out_nb; goto end; }
                if (av_audio_fifo_write(fifo, (void **)cvt, out_nb) < 0) { ret = AVERROR(ENOMEM); goto end; }
                while (av_audio_fifo_size(fifo) >= frame_size) {
                    if ((ret = encode_chunk(ofmt, enc, ost, fifo, eframe, frame_size, &pts)) < 0) goto end;
                }
            }
            if (ret != AVERROR_EOF && ret != AVERROR(EAGAIN)) {
                if (ret < 0) goto end;
            }
            ret = 0;
        } else {
            av_packet_unref(pkt);
        }
    }
    /* flush decoder */
    avcodec_send_packet(dec, NULL);
    for (;;) {
        ret = avcodec_receive_frame(dec, dframe);
        if (ret == AVERROR_EOF) { ret = 0; break; }
        if (ret == AVERROR(EAGAIN)) { ret = 0; break; }
        if (ret < 0) goto end;
        int cap = dframe->nb_samples + 256;
        if (cap > cvt_cap) {
            if (cvt) { av_freep(&cvt[0]); av_freep(&cvt); }
            if ((ret = av_samples_alloc_array_and_samples(&cvt, NULL, nch, cap, AV_SAMPLE_FMT_FLTP, 0)) < 0) goto end;
            cvt_cap = cap;
        }
        int out_nb = swr_convert(swr, cvt, cap, (const uint8_t **)dframe->extended_data, dframe->nb_samples);
        if (out_nb < 0) { ret = out_nb; goto end; }
        if (av_audio_fifo_write(fifo, (void **)cvt, out_nb) < 0) { ret = AVERROR(ENOMEM); goto end; }
        while (av_audio_fifo_size(fifo) >= frame_size) {
            if ((ret = encode_chunk(ofmt, enc, ost, fifo, eframe, frame_size, &pts)) < 0) goto end;
        }
    }
    /* pad last partial frame */
    int remain = av_audio_fifo_size(fifo);
    if (remain > 0) {
        av_audio_fifo_write(fifo, (void **)eframe->data, frame_size - remain);
        if ((ret = encode_chunk(ofmt, enc, ost, fifo, eframe, frame_size, &pts)) < 0) goto end;
    }
    avcodec_send_frame(enc, NULL);
    if ((ret = drain_encoder(ofmt, enc, ost)) < 0) goto end;
    if ((ret = av_write_trailer(ofmt)) < 0) goto end;

end:
    if (ret < 0 && ofmt) {
        char eb[128] = {0};
        av_strerror(ret, eb, sizeof(eb));
        fprintf(stderr, "wpr_convert %s -> %s failed: %s (%d)\n", inPath, outPath, eb, ret);
    }
    if (cvt) { av_freep(&cvt[0]); av_freep(&cvt); }
    if (pkt) av_packet_free(&pkt);
    if (dframe) av_frame_free(&dframe);
    if (eframe) av_frame_free(&eframe);
    if (fifo) av_audio_fifo_free(fifo);
    if (swr) swr_free(&swr);
    if (enc) avcodec_free_context(&enc);
    if (dec) avcodec_free_context(&dec);
    if (ofmt) { if (ofmt->pb) avio_closep(&ofmt->pb); avformat_free_context(ofmt); }
    if (ifmt) avformat_close_input(&ifmt);
    return ret;
}
