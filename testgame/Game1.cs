using System;
using Microsoft.Xna.Framework;
using Microsoft.Xna.Framework.Audio;
using Microsoft.Xna.Framework.Graphics;
using Microsoft.Xna.Framework.Input.Touch;

namespace Game1
{
    public class Game1 : Game
    {
        private GraphicsDeviceManager _graphics;
        private SpriteBatch _sb;
        private Texture2D _tex;
        private SoundEffect _beep;
        private float _angle;
        private double _time;
        private bool _played;
        private bool _logged;

        public Game1()
        {
            _graphics = new GraphicsDeviceManager(this);
            _graphics.PreferredBackBufferWidth = 1280;
            _graphics.PreferredBackBufferHeight = 720;
            Content.RootDirectory = "Content";
            IsMouseVisible = true;
        }

        protected override void LoadContent()
        {
            Console.WriteLine("[TestGame] LoadContent enter");
            _sb = new SpriteBatch(GraphicsDevice);
            _tex = new Texture2D(GraphicsDevice, 1, 1);
            _tex.SetData(new Color[] { Color.White });
            Console.WriteLine("[TestGame] LoadContent OK, viewport=" + GraphicsDevice.Viewport.Width + "x" + GraphicsDevice.Viewport.Height);
            try
            {
                int sr = 44100;
                int samples = sr / 3;
                byte[] pcm = new byte[samples * 2];
                for (int i = 0; i < samples; i++)
                {
                    short v = (short)(Math.Sin(2 * Math.PI * 660 * i / sr) * 6000);
                    pcm[i * 2] = (byte)(v & 0xff);
                    pcm[i * 2 + 1] = (byte)((v >> 8) & 0xff);
                }
                _beep = new SoundEffect(pcm, sr, AudioChannels.Mono);
                Console.WriteLine("[TestGame] SoundEffect created");
            }
            catch (Exception ex)
            {
                Console.WriteLine("[TestGame] SoundEffect init failed: " + ex);
            }
        }

        protected override void Update(GameTime gt)
        {
            _time += gt.ElapsedGameTime.TotalSeconds;
            _angle += (float)gt.ElapsedGameTime.TotalSeconds;
            if (!_played && _time > 0.5 && _beep != null)
            {
                _played = true;
                try
                {
                    _beep.Play();
                    Console.WriteLine("[TestGame] beep played");
                }
                catch (Exception ex)
                {
                    Console.WriteLine("[TestGame] beep failed: " + ex.Message);
                }
            }
            base.Update(gt);
        }

        protected override void Draw(GameTime gt)
        {
            if (!_logged)
            {
                _logged = true;
                Console.WriteLine("[TestGame] first Draw, viewport=" + GraphicsDevice.Viewport.Width + "x" + GraphicsDevice.Viewport.Height + " frame=" + _time.ToString("0.00"));
            }
            GraphicsDevice.Clear(new Color(20, 60, 140));
            _sb.Begin();
            int w = GraphicsDevice.Viewport.Width;
            int h = GraphicsDevice.Viewport.Height;
            _sb.Draw(_tex, new Rectangle(0, h / 2 - 4, w, 8), Color.White);
            int bx = (int)((Math.Sin(_angle) * 0.5 + 0.5) * (w - 200));
            _sb.Draw(_tex, new Rectangle(bx, h / 2 - 100, 200, 200), Color.Red);
            _sb.Draw(_tex, new Rectangle(w - 260, 60, 200, 200), Color.Green);
            _sb.End();
            base.Draw(gt);
        }
    }
}
