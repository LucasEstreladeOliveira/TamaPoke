//! Python's `random` module (MT19937, `random.seed(int)`, `getrandbits`), so a
//! test run makes the same "random" choices as link/server.py seeded the same.

pub struct PyRandom {
    mt: [u32; 624],
    i: usize,
}

impl PyRandom {
    fn init_genrand(s: u32) -> [u32; 624] {
        let mut mt = [0u32; 624];
        mt[0] = s;
        for i in 1..624 {
            mt[i] = 1812433253u32.wrapping_mul(mt[i - 1] ^ (mt[i - 1] >> 30)).wrapping_add(i as u32);
        }
        mt
    }

    /// `random.seed(n)` for a non-negative int.
    pub fn seed(n: u64) -> PyRandom {
        let key: Vec<u32> = if n >> 32 != 0 { vec![n as u32, (n >> 32) as u32] } else { vec![n as u32] };
        let mut mt = Self::init_genrand(19650218);
        let (mut i, mut j) = (1usize, 0usize);
        let mut k = 624.max(key.len());
        while k > 0 {
            mt[i] = (mt[i] ^ (mt[i - 1] ^ (mt[i - 1] >> 30)).wrapping_mul(1664525)).wrapping_add(key[j]).wrapping_add(j as u32);
            i += 1;
            j += 1;
            if i >= 624 {
                mt[0] = mt[623];
                i = 1;
            }
            if j >= key.len() {
                j = 0;
            }
            k -= 1;
        }
        k = 623;
        while k > 0 {
            mt[i] = (mt[i] ^ (mt[i - 1] ^ (mt[i - 1] >> 30)).wrapping_mul(1566083941)).wrapping_sub(i as u32);
            i += 1;
            if i >= 624 {
                mt[0] = mt[623];
                i = 1;
            }
            k -= 1;
        }
        mt[0] = 0x8000_0000;
        PyRandom { mt, i: 624 }
    }

    pub fn genrand_u32(&mut self) -> u32 {
        if self.i >= 624 {
            for k in 0..624 {
                let y = (self.mt[k] & 0x8000_0000) | (self.mt[(k + 1) % 624] & 0x7fff_ffff);
                let mut v = self.mt[(k + 397) % 624] ^ (y >> 1);
                if y & 1 != 0 {
                    v ^= 0x9908_b0df;
                }
                self.mt[k] = v;
            }
            self.i = 0;
        }
        let mut y = self.mt[self.i];
        self.i += 1;
        y ^= y >> 11;
        y ^= (y << 7) & 0x9d2c_5680;
        y ^= (y << 15) & 0xefc6_0000;
        y ^ (y >> 18)
    }

    /// `getrandbits(k)` for 1 <= k <= 32.
    pub fn getrandbits(&mut self, k: u32) -> u32 {
        self.genrand_u32() >> (32 - k)
    }
}

#[cfg(test)]
mod tests {
    use super::PyRandom;
    #[test]
    fn same_as_python() {
        let mut r = PyRandom::seed(0);
        let a: Vec<u32> = (0..3).map(|_| r.getrandbits(32)).collect();
        assert_eq!(a, vec![3626764237, 1654615998, 3255389356]);
        assert_eq!((r.getrandbits(5), r.getrandbits(1)), (28, 0));
        let b: Vec<u32> = (0..700).map(|_| r.getrandbits(32)).collect();
        assert_eq!(b[698..].to_vec(), vec![2727582523, 2877920773]);
        let mut r = PyRandom::seed(42);
        let a: Vec<u32> = (0..3).map(|_| r.getrandbits(32)).collect();
        assert_eq!(a, vec![2746317213, 478163327, 107420369]);
        assert_eq!((r.getrandbits(5), r.getrandbits(1)), (23, 0));
        let b: Vec<u32> = (0..700).map(|_| r.getrandbits(32)).collect();
        assert_eq!(b[698..].to_vec(), vec![1422277848, 4033992825]);
        let mut r = PyRandom::seed(1099511627783);
        let a: Vec<u32> = (0..3).map(|_| r.getrandbits(32)).collect();
        assert_eq!(a, vec![2635837658, 3209733218, 3500038837]);
        assert_eq!((r.getrandbits(5), r.getrandbits(1)), (30, 1));
        let b: Vec<u32> = (0..700).map(|_| r.getrandbits(32)).collect();
        assert_eq!(b[698..].to_vec(), vec![893019087, 4197262232]);
        // randrange(n): getrandbits(n.bit_length()) until below n
        let mut r = PyRandom::seed(7);
        let mut below = |n: u32| { let k = 32 - n.leading_zeros(); loop { let x = r.getrandbits(k); if x < n { return x; } } };
        let c: Vec<u32> = [25, 25, 25, 25, 25, 8, 32].iter().map(|&n| below(n)).collect();
        assert_eq!(c, vec![10, 4, 12, 20, 1, 1, 6]);
    }
}
