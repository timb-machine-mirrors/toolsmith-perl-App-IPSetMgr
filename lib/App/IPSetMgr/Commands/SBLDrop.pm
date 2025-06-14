#!/usr/bin/perl
#################################################################
#################################################################


use strict;


#################################################################
#################################################################
##
## class for SBLDrop
##
## Spamhaus maintains a free pair of lists for CIDR to drop
## traffic from.
##
## https://www.spamhaus.org/blocklists/do-not-route-or-peer/
##
## The cleanest mechanism would be to utilise the ASN set, but
## the current ASN source misses many ASN.
##
## Instead we will use the IPV4/IPV6 CIDR lists.
##
##
#################################################################
#################################################################

package App::IPSetMgr::Commands::SBLDrop;

$App::IPSetMgr::Commands::SBLDrop::VERSION = '1.0';

use App::IPSetMgr::Commands::base;
use base qw(App::IPSetMgr::Commands::base);

use App::IPSetMgr::Util::IP;

use IO::File;

use Data::Dumper;
$Data::Dumper::Indent = 1;
$Data::Dumper::Sortkeys = 1;

#################################################################
#################################################################


sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;

    my $self = $class->SUPER::new( shift || {}, @_,
            {

            '_json'     => JSON->new,

            }
	    );

    return undef
        if ! $self->main;

    $self->_json->relaxed(1);

    # And install command handler
    $self->main->add_command_handlers( $self,
        {
            'sblload'	=> 'sblload',
        } );

    return $self;
}

#################################################################
#################################################################
##

sub die { my $self = shift; return $self->main->die(@_); }
sub filename { my $self = shift; return $self->main->filename(@_); }
sub newtimer { my $self = shift; return $self->main->newtimer(@_); }
sub require_valid_setname { my $self = shift; return $self->main->require_valid_setname(@_); }
sub _add_ip { my $self = shift; return $self->main->_add_ip(@_); }
sub remove { my $self = shift; return $self->main->remove(@_); }
sub source { my $self = shift; return $self->main->source(@_); }

#################################################################
#################################################################


#################################################################
#################################################################
##
##
## bulkload a SBLDrop file.
## format of file is assumed to be lines of JSON objects
## two line formats
##
## {"cidr":"2a0b:f500::/29","sblid":"SBL366505","rir":"ripencc"}
## {"cidr":"223.254.0.0/16","sblid":"SBL212803","rir":"apnic"}
##
## or
##
## {"type":"metadata","timestamp":1749125274,"size":92565,"records":1525,"copyright":"(c) 2025 The Spamhaus Project SLU","terms":"https://www.spamhaus.org/drop/terms/"}
##


sub
_bulkload_line
{
    my $self = shift;
    my $line = shift;

    my ($j,$ip,$l,$comment);

    $j = $self->_json->decode( $line );

    if ( ! $j || ! exists $j->{'cidr'} )
    {
	return undef;
    }
    $ip = $j->{'cidr'};

    if ( ! ( $l = App::IPSetMgr::Util::IP->new( $ip ) ) )
    {
        print STDERR "Ignoring <$ip> ". $App::IPSetMgr::Util::IP::Error. "\n";
        return;
    }

    # Should now have everything
    return $self->_add_ip( $self->queue, $l, $j->{'sblid'}, $self->source, 1 );
}

sub
_bulkload_from_fh
{
    my $self = shift;
    my $fh = shift;
    my $progress = shift;

    my($fname,$line,$cnt,$work,$rv,$pp,$pstr);

    $pstr = [
        "|\r",
        "/\r",
        "-\r",
        "\\\r",
        ];

    $work = $cnt = 0;
    $self->dbh->begin_work;
    while( defined( $line = $fh->getline ) )
    {
        chomp($line);

        # remove comments/empties
        next if substr($line,0,1) eq '#';
        next if ! length($line);

        $rv = $self->_bulkload_line( $line );
        $work += $rv;
        $cnt  += $rv;
        if ($work>1000) # ticks about right
        {
            $self->dbh->commit;
            $self->dbh->begin_work;
            $work = 0;
            if ($progress)
            {
                print STDERR $pstr->[$pp++];
                $pp &= 0x03;
            }
        }
    };
    $self->dbh->commit;
    return $cnt;
}

sub
_bulkload_named_file
{
    my $self = shift;
    my($fname,$fh,$cnt);

    foreach $fname( @_ )
    {
        $self->die( "File does not exist - $fname" )
            if ! -f $fname;

        $fh = IO::File->new( $fname, 'r' );

        $self->die( "Unable to open file $fname" )
            if ! $fh;

        print STDERR "Loading $fname\n";
        $cnt = $self->_bulkload_from_fh( $fh, -t \*STDERR );
        print STDERR "Loaded $cnt entries\n";

        $fh->close;
    }
}

sub
_bulkload_files
{
    my $self = shift;
    my($fname,$fh,$fmt,$line,$loaded);
    foreach $fname( @_ )
    {
        if ( $fname eq '-' )
        {
            # stdin load
            print STDERR "Loading from STDIN";
            my $cnt = $self->_bulkload_from_fh( \*STDIN, -t \*STDERR );
            print STDERR "Loaded $cnt entries\n";
        }
        else
        {
            $self->_bulkload_named_file( $fname );
        }
    }
}

sub
sblload
{
    my $self = shift;

    my $timer = $self->newtimer( 'sblload' );

    my $rv = $self->require_valid_setname;

    $timer->end; $timer->printend;

    $self->filename;
    $timer->end; $timer->printend;
    scalar(@_);
    $timer->end; $timer->printend;

    # require filenames of some sort
    $self->die( "No filenames supplied" )
	if (! $self->filename ) && ( ! scalar(@_) );

    # Set source if not provided
    $self->source( 'sbldrop' )
	if ! $self->source;

    $self->_bulkload_files( $self->filename )
        if $self->filename;

    $self->_bulkload_files( @_ )
        if scalar(@_);

    return 0;
}


#################################################################
#################################################################
##
##


1;

#################################################################
#################################################################

__END__

=head1 NAME

B<App::IPSetMgr::Commands::SBLLoad> - Bulk load queue data

=head1 SYNOPSIS

This module handles loading of IP data.

=head2 sblload

The sblload routine loads a given SBL Drop file which contains
lines containing json objects with CIDR.

=head1 VERSION

version 1.0


=cut

#################################################################
## vi: sw=4 et
#################################################################
