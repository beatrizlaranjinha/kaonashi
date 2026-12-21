use curve25519_dalek::scalar::Scalar;

use solana_curve25519::{
    ristretto::{
        add_ristretto, multiply_ristretto, subtract_ristretto, validate_ristretto,
        PodRistrettoPoint,
    },
    scalar::PodScalar,
};

use sha2::{Digest, Sha512};

use crate::{VoteProof, VoteSumProof};

type ProofResult<T> = core::result::Result<T, String>;

// ============================================================================
// Solana ZK SDK Pedersen generators
// ============================================================================

const G_BYTES: [u8; 32] = [
    226, 242, 174, 10, 106, 188, 78, 113, 168, 132, 169, 97, 197, 0, 81, 95, 88, 227, 11, 106, 165,
    130, 221, 141, 182, 166, 89, 69, 224, 141, 45, 118,
];

const H_BYTES: [u8; 32] = [
    140, 146, 64, 180, 86, 169, 230, 220, 101, 195, 119, 161, 4, 141, 116, 95, 148, 160, 140, 219,
    127, 68, 203, 205, 123, 70, 243, 64, 72, 135, 17, 52,
];

// ============================================================================
// Point helpers
// ============================================================================

fn point_from_array(bytes: &[u8; 32], name: &str) -> ProofResult<PodRistrettoPoint> {
    let point = PodRistrettoPoint(*bytes);

    if !validate_ristretto(&point) {
        return Err(format!("{name} is not a valid Ristretto point"));
    }

    Ok(point)
}

fn split_ciphertext(ciphertext: &[u8; 64]) -> ProofResult<(PodRistrettoPoint, PodRistrettoPoint)> {
    let mut commitment_bytes = [0u8; 32];
    commitment_bytes.copy_from_slice(&ciphertext[..32]);

    let mut handle_bytes = [0u8; 32];
    handle_bytes.copy_from_slice(&ciphertext[32..]);

    let commitment = point_from_array(&commitment_bytes, "ciphertext commitment")?;

    let handle = point_from_array(&handle_bytes, "ciphertext handle")?;

    Ok((commitment, handle))
}

fn derive_bases(
    public_key: &[u8; 32],
) -> ProofResult<(PodRistrettoPoint, PodRistrettoPoint, PodRistrettoPoint)> {
    let g_base = point_from_array(&G_BYTES, "configured G_BYTES")?;

    let h_base = point_from_array(&H_BYTES, "configured H_BYTES")?;

    let public_key_point = point_from_array(public_key, "ElGamal public key")?;

    Ok((g_base, h_base, public_key_point))
}

// ============================================================================
// Scalar helpers
// ============================================================================

fn scalar_from_array(bytes: &[u8; 32], name: &str) -> ProofResult<Scalar> {
    Option::<Scalar>::from(Scalar::from_canonical_bytes(*bytes))
        .ok_or_else(|| format!("{name} is not a canonical scalar"))
}

fn scalar_to_pod(scalar: &Scalar) -> PodScalar {
    PodScalar(scalar.to_bytes())
}

// ============================================================================
// Solana Curve25519 syscall helpers
// ============================================================================

#[inline(never)]
fn add_points(
    left: &PodRistrettoPoint,
    right: &PodRistrettoPoint,
) -> ProofResult<PodRistrettoPoint> {
    add_ristretto(left, right).ok_or_else(|| "Ristretto point addition failed".to_string())
}

#[inline(never)]
fn subtract_points(
    left: &PodRistrettoPoint,
    right: &PodRistrettoPoint,
) -> ProofResult<PodRistrettoPoint> {
    subtract_ristretto(left, right).ok_or_else(|| "Ristretto point subtraction failed".to_string())
}

#[inline(never)]
fn multiply_point(scalar: &Scalar, point: &PodRistrettoPoint) -> ProofResult<PodRistrettoPoint> {
    let pod_scalar = scalar_to_pod(scalar);

    multiply_ristretto(&pod_scalar, point)
        .ok_or_else(|| "Ristretto scalar multiplication failed".to_string())
}

// Verifica uma equação Sigma da forma:
//
// base * s = proof_point + statement_point * c
//
// Esta função fica separada para reduzir o stack frame do verifier.
#[inline(never)]
fn check_sigma_equation(
    base: &PodRistrettoPoint,
    s: &Scalar,
    proof_point: &PodRistrettoPoint,
    statement_point: &PodRistrettoPoint,
    c: &Scalar,
) -> ProofResult<bool> {
    let lhs = multiply_point(s, base)?;

    let statement_times_challenge = multiply_point(c, statement_point)?;

    let rhs = add_points(proof_point, &statement_times_challenge)?;

    Ok(lhs == rhs)
}

// ============================================================================
// Fiat-Shamir challenges
// ============================================================================

#[inline(never)]
fn challenge_vote_proof(
    public_key: &[u8; 32],
    ciphertext: &[u8; 64],
    a0: &PodRistrettoPoint,
    b0: &PodRistrettoPoint,
    a1: &PodRistrettoPoint,
    b1: &PodRistrettoPoint,
) -> Scalar {
    let mut hasher = Sha512::new();

    hasher.update(b"kaonashi-vote-proof");
    hasher.update(public_key);
    hasher.update(ciphertext);

    // PodRistrettoPoint contém exatamente os 32 bytes comprimidos.
    hasher.update(a0.0);
    hasher.update(b0.0);
    hasher.update(a1.0);
    hasher.update(b1.0);

    let hash = hasher.finalize();

    let mut wide = [0u8; 64];
    wide.copy_from_slice(&hash);

    Scalar::from_bytes_mod_order_wide(&wide)
}

#[inline(never)]
fn challenge_sum_proof(
    public_key: &[u8; 32],
    aggregate_commitment: &PodRistrettoPoint,
    aggregate_handle: &PodRistrettoPoint,
    a: &PodRistrettoPoint,
    b: &PodRistrettoPoint,
) -> Scalar {
    let mut hasher = Sha512::new();

    hasher.update(b"kaonashi-vote-sum-proof");
    hasher.update(public_key);

    hasher.update(aggregate_commitment.0);
    hasher.update(aggregate_handle.0);

    hasher.update(a.0);
    hasher.update(b.0);

    let hash = hasher.finalize();

    let mut wide = [0u8; 64];
    wide.copy_from_slice(&hash);

    Scalar::from_bytes_mod_order_wide(&wide)
}

// ============================================================================
// VoteProof verification
// ============================================================================

pub fn verify_vote_proof(
    public_key: &[u8; 32],
    ciphertext: &[u8; 64],
    proof: &VoteProof,
) -> ProofResult<()> {
    let (g_base, h_base, public_key_point) = derive_bases(public_key)?;

    let (commitment, handle) = split_ciphertext(ciphertext)?;

    let a0 = point_from_array(&proof.a0, "VoteProof a0")?;

    let b0 = point_from_array(&proof.b0, "VoteProof b0")?;

    let c0 = scalar_from_array(&proof.c0, "VoteProof c0")?;

    let s0 = scalar_from_array(&proof.s0, "VoteProof s0")?;

    let a1 = point_from_array(&proof.a1, "VoteProof a1")?;

    let b1 = point_from_array(&proof.b1, "VoteProof b1")?;

    let c1 = scalar_from_array(&proof.c1, "VoteProof c1")?;

    let s1 = scalar_from_array(&proof.s1, "VoteProof s1")?;

    // ------------------------------------------------------------
    // Fiat-Shamir challenge
    // ------------------------------------------------------------

    let expected_challenge = challenge_vote_proof(public_key, ciphertext, &a0, &b0, &a1, &b1);

    let combined_challenge = &c0 + &c1;

    if combined_challenge != expected_challenge {
        return Err("VoteProof challenge check failed".to_string());
    }

    // ------------------------------------------------------------
    // Branch 0
    //
    // commitment = 0G + rH
    // handle     = rP
    //
    // H*s0 = a0 + commitment*c0
    // P*s0 = b0 + handle*c0
    // ------------------------------------------------------------

    let check_zero_commitment = check_sigma_equation(&h_base, &s0, &a0, &commitment, &c0)?;

    if !check_zero_commitment {
        return Err("VoteProof branch 0 commitment equation failed".to_string());
    }

    let check_zero_handle = check_sigma_equation(&public_key_point, &s0, &b0, &handle, &c0)?;

    if !check_zero_handle {
        return Err("VoteProof branch 0 handle equation failed".to_string());
    }

    // ------------------------------------------------------------
    // Branch 1
    //
    // commitment = G + rH
    //
    // commitment - G = rH
    //
    // H*s1 = a1 + (commitment-G)*c1
    // P*s1 = b1 + handle*c1
    // ------------------------------------------------------------

    let commitment_minus_one = subtract_points(&commitment, &g_base)?;

    let check_one_commitment = check_sigma_equation(&h_base, &s1, &a1, &commitment_minus_one, &c1)?;

    if !check_one_commitment {
        return Err("VoteProof branch 1 commitment equation failed".to_string());
    }

    let check_one_handle = check_sigma_equation(&public_key_point, &s1, &b1, &handle, &c1)?;

    if !check_one_handle {
        return Err("VoteProof branch 1 handle equation failed".to_string());
    }

    Ok(())
}

// ============================================================================
// VoteSumProof helpers
// ============================================================================

#[inline(never)]
fn aggregate_ciphertexts(
    encrypted_vote: &[[u8; 64]],
) -> ProofResult<(PodRistrettoPoint, PodRistrettoPoint)> {
    let first_ciphertext = encrypted_vote
        .first()
        .ok_or_else(|| "Cannot aggregate an empty encrypted vote".to_string())?;

    let (mut aggregate_commitment, mut aggregate_handle) = split_ciphertext(first_ciphertext)?;

    for ciphertext in encrypted_vote.iter().skip(1) {
        let (commitment, handle) = split_ciphertext(ciphertext)?;

        aggregate_commitment = add_points(&aggregate_commitment, &commitment)?;

        aggregate_handle = add_points(&aggregate_handle, &handle)?;
    }

    Ok((aggregate_commitment, aggregate_handle))
}

// ============================================================================
// VoteSumProof verification
// ============================================================================

pub fn verify_vote_sum_proof(
    public_key: &[u8; 32],
    encrypted_vote: &[[u8; 64]],
    proof: &VoteSumProof,
) -> ProofResult<()> {
    if encrypted_vote.is_empty() {
        return Err("Cannot verify VoteSumProof for an empty encrypted vote".to_string());
    }

    let (aggregate_commitment, aggregate_handle) = aggregate_ciphertexts(encrypted_vote)?;

    let (g_base, h_base, public_key_point) = derive_bases(public_key)?;

    let a = point_from_array(&proof.a, "VoteSumProof a")?;

    let b = point_from_array(&proof.b, "VoteSumProof b")?;

    let c = scalar_from_array(&proof.c, "VoteSumProof c")?;

    let s = scalar_from_array(&proof.s, "VoteSumProof s")?;

    // ------------------------------------------------------------
    // Fiat-Shamir challenge
    // ------------------------------------------------------------

    let expected_challenge =
        challenge_sum_proof(public_key, &aggregate_commitment, &aggregate_handle, &a, &b);

    if c != expected_challenge {
        return Err("VoteSumProof challenge check failed".to_string());
    }

    // ------------------------------------------------------------
    // A soma dos ciphertexts tem de cifrar exatamente 1:
    //
    // aggregate_commitment = G + r_total H
    // aggregate_handle     = r_total P
    //
    // Portanto:
    //
    // aggregate_commitment - G = r_total H
    //
    // H*s = a + (aggregate_commitment-G)*c
    // P*s = b + aggregate_handle*c
    // ------------------------------------------------------------

    let commitment_minus_one = subtract_points(&aggregate_commitment, &g_base)?;

    let check_commitment = check_sigma_equation(&h_base, &s, &a, &commitment_minus_one, &c)?;

    if !check_commitment {
        return Err("VoteSumProof commitment equation failed".to_string());
    }

    let check_handle = check_sigma_equation(&public_key_point, &s, &b, &aggregate_handle, &c)?;

    if !check_handle {
        return Err("VoteSumProof handle equation failed".to_string());
    }

    Ok(())
}

// ============================================================================
// Full encrypted vote verification
// ============================================================================

pub fn verify_encrypted_vote_proofs(
    public_key: &[u8; 32],
    encrypted_vote: &[[u8; 64]],
    vote_proofs: &[VoteProof],
    vote_sum_proof: &VoteSumProof,
) -> ProofResult<()> {
    if encrypted_vote.is_empty() {
        return Err("Encrypted vote cannot be empty".to_string());
    }

    if encrypted_vote.len() != vote_proofs.len() {
        return Err(format!(
            "Expected {} vote proofs, got {}",
            encrypted_vote.len(),
            vote_proofs.len(),
        ));
    }

    for (index, (ciphertext, proof)) in encrypted_vote.iter().zip(vote_proofs.iter()).enumerate() {
        verify_vote_proof(public_key, ciphertext, proof).map_err(|verification_error| {
            format!(
                "VoteProof failed at index {index}: \
                 {verification_error}"
            )
        })?;
    }

    verify_vote_sum_proof(public_key, encrypted_vote, vote_sum_proof)
        .map_err(|verification_error| format!("VoteSumProof failed: {verification_error}"))?;

    Ok(())
}
